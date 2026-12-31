part of 'figure_view.dart';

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

// 改字号或键盘挤窄可用区域时，只让输入框换行，不重建正在编辑的文本和焦点。
Widget _numberFields(FigureNode n, List<Widget> fields, double gap) {
  final requested = n.type == 'grid'
      ? n.number('columns', 2).toInt().clamp(1, 24)
      : fields.length;
  final unit =
      n.children.map((v) => v.str('unit').runes.length).reduce(math.max);
  return LayoutBuilder(
    builder: (context, bounds) {
      final scale = MediaQuery.textScalerOf(context);
      // 输入框两侧内边距、约八位数字和单位。
      final minWidth =
          26 + scale.scale(15.5) * 4.5 + math.min(88, scale.scale(13) * unit);
      final available = bounds.hasBoundedWidth
          ? bounds.maxWidth
          : (minWidth + gap) * requested - gap;
      final columns =
          ((available + gap) / (minWidth + gap)).floor().clamp(1, requested);
      final width = (available - gap * (columns - 1)) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        crossAxisAlignment: WrapCrossAlignment.end,
        children: [
          for (final field in fields)
            SizedBox(key: field.key, width: width, child: field),
        ],
      );
    },
  );
}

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
  final numberFields = (n.type == 'row' || n.type == 'grid') &&
      n.children.length > 1 &&
      !n.props.containsKey('height') &&
      !n.props.containsKey('size') &&
      !n.props.containsKey('wrap') &&
      n.children.every((v) => v.type == 'input' && v.str('type') == 'number');
  Widget child = numberFields
      ? _numberFields(n, body, n.props.containsKey('gap') ? gap : 8)
      : n.type == 'grid'
          ? _grid(n, body, gap)
          : _flow(n, body, gap);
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
