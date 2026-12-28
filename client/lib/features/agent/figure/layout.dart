part of 'figure_view.dart';

class FigureIconPainter extends CustomPainter {
  const FigureIconPainter(this.name, this.color);
  final String name;
  final Color color;
  static final _paths = <String, Path>{};

  @override
  void paint(Canvas canvas, Size size) {
    final path = _paths.putIfAbsent(
      name,
      () => figureSvgPath(figureIconPaths[name]!),
    );
    final scale = size.shortestSide / 24;
    canvas.save();
    canvas.translate(
      (size.width - size.shortestSide) / 2,
      (size.height - size.shortestSide) / 2,
    );
    canvas.scale(scale);
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.7
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(FigureIconPainter oldDelegate) =>
      name != oldDelegate.name || color != oldDelegate.color;
}

Widget _icon(String name, Color color, [double size = 18]) => CustomPaint(
    size: Size.square(size), painter: FigureIconPainter(name, color));

Widget _text(BuildContext context, FigureNode n, List<Widget> children) {
  final caption = n.type == 'caption' || n.str('style') == 'caption';
  final title = n.type == 'title' ||
      const {'heading', 'section'}.contains(n.str('style'));
  final size =
      const {'sm': 13.0, 'md': 16.0, 'lg': 19.0, 'xl': 23.0, '2xl': 28.0}[n.str(
            'size',
          )] ??
          n.dim('size')?.clamp(8, 64) ??
          (caption
              ? 12.5
              : title
                  ? 16.0
                  : 14.0);
  final weight = switch (n.str('weight')) {
    'bold' => 700,
    'semibold' => 600,
    'medium' => 500,
    'normal' => 400,
    _ => n.number('weight', title ? 700 : 400).toInt(),
  };
  final align = switch (n.str('textAlign')) {
    'center' => TextAlign.center,
    'end' || 'right' => TextAlign.end,
    'justify' => TextAlign.justify,
    _ => TextAlign.start,
  };
  final style = TextStyle(
    fontSize: size,
    height: title ? 1.32 : 1.5,
    color: _color(context, n.props['color'], foreground: true) ??
        (caption ? _secondary(context) : null),
    fontWeight: FontWeight.values[(weight ~/ 100 - 1).clamp(0, 8)],
    fontFeatures: n.props['tabularNums'] == true
        ? const [FontFeature.tabularFigures()]
        : null,
  );
  if (children.isNotEmpty) {
    return DefaultTextStyle.merge(
      style: style,
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: children,
      ),
    );
  }
  final text = Text(n.content.trim(), style: style, textAlign: align);
  if (n.str('subtitle').isEmpty && n.str('tag').isEmpty) return text;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _tagged(
        context,
        text,
        n.str('tag'),
        tone:
            n.type == 'title' ? _semanticTone(n.props['tone']) ?? 'gray' : null,
        pill: n.type == 'title',
      ),
      if (n.str('subtitle').isNotEmpty)
        Text(
          n.str('subtitle'),
          style: TextStyle(color: AppThemeTokens.of(context).textSecondary),
        ),
    ],
  );
}

// tone 只选择内置类别，background / color 仍可直接表达实色数据。
String? _semanticTone(Object? raw) => switch (raw) {
      'success' => 'green',
      'danger' => 'red',
      'warning' => 'orange',
      'info' => 'blue',
      String s when figureColors.contains(s) => s,
      _ => null,
    };

BoxDecoration _category(
  String tone,
  bool dark, {
  double radius = 12,
  bool border = true,
}) {
  final color = figureSeriesColor(tone, dark: dark);
  return BoxDecoration(
    color: color.withValues(alpha: dark ? .12 : .09),
    border: border
        ? Border.all(color: color.withValues(alpha: dark ? .55 : .42))
        : null,
    borderRadius: BorderRadius.circular(radius),
  );
}

Widget _tagged(
  BuildContext context,
  Widget title,
  String tag, {
  String? tone,
  bool pill = false,
}) {
  if (tag.isEmpty) return title;
  final tokens = AppThemeTokens.of(context);
  return LayoutBuilder(
    builder: (context, box) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      spacing: 8,
      children: [
        Expanded(child: title),
        Container(
          constraints: BoxConstraints(maxWidth: box.maxWidth * .39),
          padding: pill
              ? const EdgeInsets.symmetric(horizontal: 8, vertical: 2)
              : null,
          decoration: pill
              ? _category(tone ?? 'gray', tokens.isDark,
                  border: false, radius: 14)
              : null,
          child: Text(
            tag,
            textAlign: pill ? TextAlign.center : TextAlign.end,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.55,
              color: tone == null
                  ? tokens.textSecondary
                  : figureTextColor(tone, dark: tokens.isDark),
            ),
          ),
        ),
      ],
    ),
  );
}

MainAxisAlignment _justify(String s) => switch (s) {
      'center' => MainAxisAlignment.center,
      'end' || 'flex-end' => MainAxisAlignment.end,
      'between' || 'space-between' => MainAxisAlignment.spaceBetween,
      'around' || 'space-around' => MainAxisAlignment.spaceAround,
      'evenly' || 'space-evenly' => MainAxisAlignment.spaceEvenly,
      _ => MainAxisAlignment.start,
    };

CrossAxisAlignment _align(String s, bool row) => switch (s) {
      'center' => CrossAxisAlignment.center,
      'end' || 'flex-end' => CrossAxisAlignment.end,
      'start' || 'flex-start' => CrossAxisAlignment.start,
      _ => row ? CrossAxisAlignment.center : CrossAxisAlignment.stretch,
    };

// 只预留确定宽度。色块、图例等组成的内层行也有确定宽度，
// 不能让它与文字、弹性空白等分剩余空间。百分比以当前行宽为准。
double? _rowWidth(FigureNode n, double width) {
  if (n.type == 'button' && _iconOnly(n)) return 40;
  if (n.type == 'icon') return n.number('size', 18).clamp(8, 96);
  if (n.type == 'spacer') return n.dim('size', width);
  if (!const {
    'box',
    'card',
    'col',
    'column',
    'row',
    'grid',
    'grid-item',
    'svg',
  }.contains(n.type)) {
    return null;
  }
  final explicit = n.dim('width', width) ?? n.dim('size', width);
  if (explicit != null || n.type != 'row') return explicit;
  if (n.children.isEmpty || n.props.containsKey('border')) return null;
  var sum = _padding(n.props['padding'], 0).horizontal +
      n.number('gap', 8).clamp(0.0, 80.0) * (n.children.length - 1);
  for (final child in n.children) {
    final size = _rowWidth(child, width);
    if (size == null || child.number('flex') > 0) return null;
    sum += size;
  }
  return sum;
}

Widget _flow(FigureNode n, List<Widget> children, double gap) {
  final row = n.type == 'row';
  final main = _justify(n.str('justify'));
  final cross = _align(n.str('align'), row);
  if ((n.props['wrap'] == true || n.str('wrap') == 'wrap') &&
      const {'row', 'col', 'column'}.contains(n.type)) {
    return Wrap(
      direction: row ? Axis.horizontal : Axis.vertical,
      spacing: gap,
      runSpacing: gap,
      alignment: WrapAlignment.values[main.index],
      crossAxisAlignment: switch (cross) {
        CrossAxisAlignment.center => WrapCrossAlignment.center,
        CrossAxisAlignment.end => WrapCrossAlignment.end,
        _ => WrapCrossAlignment.start,
      },
      children: children,
    );
  }
  if (n.children.isEmpty && n.text.isNotEmpty) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: main,
      crossAxisAlignment: cross,
      spacing: gap,
      children: children,
    );
  }
  if (!row) {
    // 正文在滚动视口中没有固定高度。仅在容器明确给出高度时分配剩余空间。
    if (n.dim('height') != null || n.dim('size') != null) {
      final lead = children.length - n.children.length;
      children = [
        ...children.take(lead),
        for (final (i, item) in n.children.indexed)
          if (item.number('flex') >= 1 ||
              item.type == 'spacer' && item.dim('size') == null)
            Expanded(
              key: children[i + lead].key,
              flex: item.number('flex', 1).toInt().clamp(1, 100),
              child: children[i + lead],
            )
          else
            children[i + lead],
      ];
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: gap,
      mainAxisAlignment: main,
      crossAxisAlignment: cross,
      children: children,
    );
  }
  return LayoutBuilder(
    builder: (context, bounds) {
      if (!bounds.hasBoundedWidth) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          spacing: gap,
          crossAxisAlignment: cross,
          children: children,
        );
      }
      final widgets = <Widget>[];
      final items = n.children;
      var hasSpacer = false;
      final width = bounds.maxWidth;
      var reserved = gap * math.max(0, children.length - 1);
      for (final (i, child) in children.indexed) {
        final item = items[i];
        final flex = item.number('flex').toInt().clamp(0, 100);
        final space = item.type == 'spacer' && item.dim('size') == null;
        final block = item.type == 'button' &&
            item.props['block'] == true &&
            !_iconOnly(item);
        hasSpacer |= space;
        if (flex > 0 || space || block) {
          widgets.add(
            Expanded(key: child.key, flex: math.max(flex, 1), child: child),
          );
        } else if (_rowWidth(item, width) case final fixed?) {
          reserved += fixed;
          widgets.add(
            ConstrainedBox(
              key: child.key,
              constraints: BoxConstraints(maxWidth: width),
              child: child,
            ),
          );
        } else {
          widgets.add(Flexible(key: child.key, child: child));
        }
      }
      // 固定内容已排不下时换行，不能再让 Flex 分配负的剩余空间。
      if (reserved > width ||
          reserved == width && widgets.any((w) => w is Flexible)) {
        return Wrap(spacing: gap, runSpacing: gap, children: children);
      }
      if (hasSpacer) {
        // Flexible 的剩余份额不会再分给 Spacer。先约束普通项，让空白获得实际余量。
        // 弹性留白只占内容用剩的空间。若把它算作一列，标题和页码之间会
        // 保留整整三分之一的空白，手机上的短标题也会被提前挤到第二行。
        var slots = 0;
        for (final (i, w) in widgets.indexed) {
          if (w is Flexible && items[i].type != 'spacer') slots += w.flex;
        }
        final cap = (width - reserved) / math.max(1, slots);
        for (final (i, w) in widgets.indexed) {
          if (w is Flexible && w.fit == FlexFit.loose) {
            widgets[i] = ConstrainedBox(
              key: w.key,
              constraints: BoxConstraints(maxWidth: cap),
              child: w.child,
            );
          }
        }
      }
      return Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: main,
        crossAxisAlignment: cross,
        spacing: gap,
        children: widgets,
      );
    },
  );
}

bool _tile(FigureNode node) =>
    node.type == 'grid-item' &&
    (node.str('icon').isNotEmpty ||
        node.str('title').isNotEmpty ||
        node.props.containsKey('tone'));

Widget _grid(FigureNode n, List<Widget> children, double gap) {
  final count = n.number('columns', 2).toInt().clamp(1, 24);
  if (n.children.isNotEmpty && n.children.every(_tile)) {
    // 先按等宽排字，再将同排卡片拉到最高项的高度。无需固定高度或裁字。
    return Table(
      defaultVerticalAlignment: TableCellVerticalAlignment.intrinsicHeight,
      children: [
        for (var i = 0; i < children.length; i += count)
          TableRow(
            children: [
              for (var j = 0; j < count; j++)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    gap * j / count,
                    i == 0 ? 0 : gap,
                    gap * (count - j - 1) / count,
                    0,
                  ),
                  child: children.elementAtOrNull(i + j) ??
                      const SizedBox.shrink(),
                ),
            ],
          ),
      ],
    );
  }
  return LayoutBuilder(
    builder: (context, bounds) => Column(
      spacing: gap,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < children.length; i += count)
          Row(
            spacing: math.min(gap, bounds.maxWidth / count),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var j = 0; j < count; j++)
                Expanded(
                  child: children.elementAtOrNull(i + j) ??
                      const SizedBox.shrink(),
                ),
            ],
          ),
      ],
    ),
  );
}

EdgeInsets _padding(Object? raw, double fallback) {
  if (raw is List && raw.length == 2) {
    return EdgeInsets.symmetric(
      vertical: (_number(raw[0]) ?? 0).clamp(0, 80),
      horizontal: (_number(raw[1]) ?? 0).clamp(0, 80),
    );
  }
  return EdgeInsets.all((_number(raw) ?? fallback).clamp(0, 80));
}

// Column 在主轴上给子项无限高度，百分比高度以最近明确指定的容器为参照。
class _Height extends InheritedWidget {
  const _Height(this.value, {required super.child});
  final double value;
  @override
  bool updateShouldNotify(_Height oldWidget) => oldWidget.value != value;
}

Widget _sized(FigureNode n, Widget child, {bool fill = false}) {
  return LayoutBuilder(
    builder: (context, bounds) {
      final size = n.dim('size', bounds.maxWidth);
      final h = bounds.hasBoundedHeight
          ? bounds.maxHeight
          : context.dependOnInheritedWidgetOfExactType<_Height>()?.value;
      final width = n.dim('width', bounds.maxWidth) ?? size;
      final height = n.dim('height', h) ?? size;
      final minimum = n.dim('minHeight', h) ?? 0;
      final content = ConstrainedBox(
        constraints: BoxConstraints(minHeight: minimum),
        child: SizedBox(
          width: width ??
              (fill && bounds.hasBoundedWidth ? bounds.maxWidth : null),
          height: height,
          child: height == null ? child : _Height(height, child: child),
        ),
      );
      if (width == null) return content;
      return Align(
        widthFactor: 1,
        heightFactor: 1,
        alignment: Alignment.centerLeft,
        child: content,
      );
    },
  );
}

double _radius(FigureNode n, bool card) =>
    const {
      'none': 0.0,
      'sm': 5.0,
      'md': 9.0,
      'lg': 14.0,
      'xl': 20.0,
      'full': 2000.0,
    }[n.str('radius')] ??
    n.dim('radius') ??
    (card
        ? 14
        : n.props.containsKey('border')
            ? 12
            : 0);

Widget _box(BuildContext context, FigureNode n, List<Widget> children) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  final card = n.type == 'card';
  final tile = _tile(n);
  final tone = _semanticTone(n.props['tone']);
  final compact = tile && n.str('title').isEmpty;
  final gap = n
      .number(
        'gap',
        card
            ? 14
            : tile
                ? 4
                : n.type == 'row' || n.type == 'grid' && n.children.any(_tile)
                    ? 8
                    : 0,
      )
      .clamp(0.0, 80.0);
  final border = n.props['border'];
  final line = AppThemeTokens.of(context).divider;
  final outline = border is Map
      ? Border.all(
          color: _color(context, border['color']) ?? line,
          width: (_number(border['size']) ?? 1).clamp(0, 8),
        )
      : border == true || border is String || (card || tile) && border != false
          ? Border.all(color: _color(context, border) ?? line)
          : null;
  final bg = _color(context, n.props['background']) ??
      (card ? AppThemeTokens.of(context).card : null);
  final body = <Widget>[
    if (tile && n.str('icon').isNotEmpty)
      Align(
        alignment: compact ? Alignment.center : Alignment.centerLeft,
        child: _icon(
          n.str('icon'),
          compact
              ? AppThemeTokens.of(context).textSecondary
              : figureSeriesColor(tone ?? 'blue', dark: dark),
          compact ? 16 : 18,
        ),
      ),
    if ((card || tile) && n.str('title').isNotEmpty)
      Text(
        n.str('title'),
        style: TextStyle(
          fontSize: tile ? 14.5 : 16,
          height: 1.4,
          fontWeight: FontWeight.w700,
        ),
      ),
    if (card && n.str('subtitle').isNotEmpty)
      Text(
        n.str('subtitle'),
        style: TextStyle(
            fontSize: 13, color: AppThemeTokens.of(context).textSecondary),
      ),
    ...children,
  ];
  Widget child = n.type == 'grid' ? _grid(n, body, gap) : _flow(n, body, gap);
  if (tone == null && bg != null && bg.a > .75) {
    final ink =
        bg.computeLuminance() < .35 ? Colors.white : const Color(0xff20242a);
    child = DefaultTextStyle.merge(
      style: TextStyle(color: ink),
      child: child,
    );
  }
  final container = Container(
    clipBehavior: n.props['clip'] == true ? Clip.antiAlias : Clip.none,
    decoration: tone != null
        ? _category(
            tone,
            dark,
            radius: n.props.containsKey('radius')
                ? _radius(n, card || tile)
                : card
                    ? 14
                    : 12,
          )
        : BoxDecoration(
            color: bg,
            border: outline,
            borderRadius: BorderRadius.circular(_radius(n, card || tile)),
          ),
    padding: _padding(
      n.props['padding'],
      card
          ? 15
          : compact
              ? 8
              : tile || tone != null
                  ? 10
                  : 0,
    ),
    child: child,
  );
  if (n.type == 'row' &&
      !n.props.keys.any(
        const {'width', 'size', 'height', 'minHeight'}.contains,
      )) {
    return container;
  }
  return _sized(n, container, fill: n.type == 'box');
}

bool _iconOnly(FigureNode n) =>
    n.children.length == 1 && n.children.single.type == 'icon';

Widget _button(
  BuildContext context,
  FigureNode n,
  List<Widget> children,
  VoidCallback? click,
) {
  final block = n.props['block'] == true;
  final solid = !const {'outline', 'ghost'}.contains(n.str('variant'));
  final square = _iconOnly(n);
  final color = AppThemeTokens.of(context).textPrimary;
  final child = children.isEmpty
      ? Text(n.str('label', n.text), style: const TextStyle(fontSize: 14))
      : Wrap(
          spacing: 4,
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: children,
        );
  return Align(
    widthFactor: 1,
    heightFactor: 1,
    alignment: Alignment.centerLeft,
    child: SizedBox(
      width: square
          ? 40
          : block
              ? double.infinity
              : null,
      height: square ? 40 : null,
      child: TextButton(
        onPressed:
            n.props['disabled'] == true || !n.events.containsKey('onClick')
                ? null
                : click,
        style: TextButton.styleFrom(
          minimumSize: const Size(40, 40),
          padding: square ? EdgeInsets.zero : null,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          foregroundColor: solid
              ? (color.computeLuminance() < .4 ? Colors.white : Colors.black)
              : color,
          backgroundColor: solid ? color : null,
          side: solid || n.str('variant') == 'ghost'
              ? null
              : BorderSide(
                  color: n.props.containsKey('color')
                      ? color
                      : AppThemeTokens.of(context).divider,
                ),
        ),
        child: child,
      ),
    ),
  );
}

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
                      : const Icon(Icons.circle, size: 6),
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

Widget? _layout(
  BuildContext context,
  FigureNode n,
  List<Widget> children,
  VoidCallback? click,
) {
  if (n.text.isNotEmpty &&
      const {
        'box',
        'card',
        'column',
        'col',
        'row',
        'grid',
        'grid-item',
        'list',
        'list-item',
      }.contains(n.type)) {
    final small = _tile(n) ||
        n.type == 'list-item' &&
            (n.str('label').isNotEmpty || n.props.containsKey('tone')) &&
            n.str('icon').isEmpty;
    children = [
      Text(
        n.text.trim(),
        style: TextStyle(
          fontSize: small ? 12.5 : 14,
          height: 1.5,
          color: small && n.str('title').isNotEmpty
              ? n.props.containsKey('tone')
                  ? figureTextColor('gray',
                      dark: AppThemeTokens.of(context).isDark)
                  : AppThemeTokens.of(context).textSecondary
              : null,
        ),
        textAlign: _tile(n) && n.str('title').isEmpty ? TextAlign.center : null,
      ),
    ];
  }
  switch (n.type) {
    case 'box':
    case 'card':
    case 'column':
    case 'col':
    case 'row':
    case 'grid':
    case 'grid-item':
      return _box(context, n, children);
    case 'title':
    case 'text':
    case 'caption':
    case '#text':
      return _text(context, n, children);
    case 'button':
      return _button(context, n, children, click);
    case 'spacer':
      return SizedBox.square(dimension: n.dim('size') ?? 0);
    case 'divider':
      return Divider(
        height: n.dim('height') ?? 1,
        thickness: .75,
        color: _color(context, n.props['color']) ??
            AppThemeTokens.of(context).divider,
      );
    case 'icon':
      return _icon(
        n.str('name'),
        _color(context, n.props['color'], foreground: true) ??
            IconTheme.of(context).color ??
            AppThemeTokens.of(context).textPrimary,
        n.number('size', 18).clamp(8, 96),
      );
    case 'list':
      return _list(context, n, children);
    case 'sequence':
      return _sequence(context, n);
    case 'list-item':
      return _listItem(context, n, children);
    default:
      return null;
  }
}
