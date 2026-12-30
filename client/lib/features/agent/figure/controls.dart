part of 'figure_view.dart';

Widget _component(BuildContext context, FigureNode n, List<Widget> children,
    ValueChanged<Object?>? change) {
  final t = AppThemeTokens.of(context);
  final reduced = MediaQuery.disableAnimationsOf(context);
  final label = n.str('label');
  final value = n.props['value'];
  final unit = n.str('unit');
  final color = n.str('color', n.str('accent', 'blue'));
  final ink = figureTextColor(color, dark: t.isDark);
  final fill = figureSeriesColor(color, dark: t.isDark);
  String reading(Object? v) {
    if (n.type == 'metric' && v is num) {
      // 明确给出小数位时保留末尾的零，未指定时小读数保留三位有效数字。
      final digits = n.props['digits'];
      if (digits is num) {
        final value = v == 0 ? 0.0 : v.toDouble();
        return '${formatFigureNumber(value, digits: digits.toInt())}$unit';
      }
      if (v != 0 && v.abs() < 1) {
        return '${double.parse(v.toStringAsPrecision(3))}$unit';
      }
    }
    return '${figureDisplay(v, digits: n.number("digits", 2).toInt())}$unit';
  }

  Widget stack(List<Widget> items) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: items);
  Widget pair(String title, String amount) => Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            if (title.isNotEmpty) Text(title),
            Text(amount,
                style: TextStyle(
                    color: ink,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()]))
          ]);
  switch (n.type) {
    case 'slider':
    case 'stepper':
      final (min, step, count) = n.controlRange;
      final index = ((n.number('value') - min) / step).clamp(0, count).round();
      // 按有效数字消除相加的尾差，保留微小步长和大偏移量下可区分的档位。
      double clean(num v) {
        final rounded = double.parse(v.toStringAsPrecision(15));
        return (rounded - v).abs() <= step * 1e-7 ? rounded : v.toDouble();
      }
      double at(int i) {
        if (i == 0) return min;
        final v = min + i * step;
        // 正负相抵时只消除起点量级的浮点尾差，保留独立的小量值。
        return (v.abs() <= min.abs() * 1e-15 ? 0.0 : clean(v))
            .clamp(min, n.number('max', min + 100));
      }
      void select(int i) => change!(at(i));
      if (n.type == 'slider') {
        String tick(num v) {
          final rounded = clean(v);
          final digits =
              rounded.abs() < 1e15 && rounded == rounded.truncateToDouble()
                  ? rounded.toInt().toString()
                  : rounded.toString();
          return unit.trim().isEmpty ? digits : '$digits ${unit.trim()}';
        }

        final bounds = TextStyle(
            color: t.textSecondary,
            fontSize: 12,
            fontFeatures: const [FontFeature.tabularFigures()]);
        return stack([
          pair(label, tick(value as num)),
          // 离散 Slider 依赖动画推进滑块，关闭动效时直接传入取整后的档位。
          Slider(
              value: index.toDouble(),
              max: count.toDouble(),
              divisions: reduced || count == 0 ? null : count,
              activeColor: fill,
              semanticFormatterCallback: (v) => tick(at(v.round())),
              onChanged: change == null || count == 0
                  ? null
                  : (v) {
                      if (v.round() != index) select(v.round());
                    }),
          if (n.props['marks'] case final List marks when marks.isNotEmpty)
            Wrap(alignment: WrapAlignment.spaceBetween, children: [
              for (final mark in marks)
                Text(figureDisplay(mark is Map ? mark['label'] : mark))
            ])
          else
            // 上限用最后一个可选档位。步长不整除区间时，声明的 max 不可达。
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Text(tick(min), style: bounds)),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(tick(at(count)),
                      style: bounds, textAlign: TextAlign.end)),
            ]),
        ]);
      }
      final previous = IconButton.filledTonal(
          tooltip: '上一步',
          onPressed:
              change == null || index == 0 ? null : () => select(index - 1),
          icon: const Icon(Icons.remove));
      final current = Text(
          [if (label.isNotEmpty) label, reading(value)].join(' '),
          textAlign: TextAlign.center,
          style: TextStyle(color: ink, fontWeight: FontWeight.w600));
      final next = IconButton.filledTonal(
          tooltip: '下一步',
          onPressed:
              change == null || index == count ? null : () => select(index + 1),
          icon: const Icon(Icons.add));
      return LayoutBuilder(builder: (context, box) {
        if (box.maxWidth < 96 + MediaQuery.textScalerOf(context).scale(56)) {
          return stack([
            current,
            Wrap(alignment: WrapAlignment.center, children: [previous, next]),
          ]);
        }
        return Row(children: [previous, Expanded(child: current), next]);
      });
    case 'segmented':
      final options = n.props['options'] as List;
      Widget option(Object? item) {
        final v = item is Map ? item['value'] : item;
        return ChoiceChip(
            label: Text(figureDisplay(item is Map ? item['label'] : item)),
            selected: _sameValue(value, v),
            showCheckmark: false,
            onSelected: change == null ? null : (_) => change(v));
      }
      return stack([
        if (label.isNotEmpty) Text(label),
        Wrap(
            key: reduced ? ValueKey(value) : null,
            spacing: 6,
            runSpacing: 4,
            children: options.map(option).toList())
      ]);
    case 'checkbox':
      return CheckboxListTile(
          key: reduced ? ValueKey(value) : null,
          value: value as bool,
          onChanged: change,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(label, style: DefaultTextStyle.of(context).style));
    case 'metric':
      return stack([
        if (label.isNotEmpty)
          Text(label, style: TextStyle(color: t.textSecondary)),
        Text(reading(value),
            style: TextStyle(
                color: ink, fontSize: 24, fontWeight: FontWeight.bold))
      ]);
    case 'progress':
      final max = n.props['max'] as num? ?? 100;
      final frac = (value as num) / max;
      final before = (n.props['before'] as num? ?? 0) / max;
      return stack([
        pair(
            label,
            n.props['showMax'] == true
                ? '${figureDisplay(value)} / ${reading(max)}'
                : reading(value)),
        ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Stack(children: [
              Container(height: 10, color: t.surfaceMuted),
              FractionallySizedBox(
                  widthFactor: frac, child: Container(height: 10, color: fill)),
              if (before > 0)
                FractionallySizedBox(
                    widthFactor: before,
                    child: Container(
                        height: 10, color: ink.withValues(alpha: .55))),
              if (n.props.containsKey('target'))
                Align(
                    alignment: Alignment(
                        2 * ((n.props['target'] as num) / max) - 1, 0),
                    child:
                        Container(width: 2, height: 10, color: t.textPrimary))
            ]))
      ]);
    case 'bar_chart':
      if (n.props.containsKey('labels')) return _GroupedBars(n);
      return _seriesChart(context, n, reading);
    case 'donut_chart':
      return _seriesChart(context, n, reading);
    case 'callout':
      final tone = n.str('tone', 'blue');
      final text =
          TextStyle(color: figureTextColor(tone, dark: t.isDark), height: 1.55);
      final title = n.str('title');
      final inline = n.props['inline'] == true && title.isNotEmpty;
      return Container(
          decoration: _category(tone, t.isDark, border: false),
          padding: const EdgeInsets.all(14),
          child: stack([
            if (title.isNotEmpty && !inline)
              Text(title, style: text.copyWith(fontWeight: FontWeight.w700)),
            if (inline)
              Text.rich(TextSpan(style: text, children: [
                TextSpan(
                    text: '$title  ',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                TextSpan(text: n.content)
              ]))
            else if (n.content.isNotEmpty)
              Text(n.content, style: text),
            ...children
          ]));
    case 'table':
      return stack([
        if (n.str('caption').isNotEmpty) Text(n.str('caption')),
        _FigureTable(
            columns: n.props['columns'] as List, rows: n.props['rows'] as List)
      ]);
    case 'math':
      final expr = prepareFigureTex(n.str('tex', n.content));
      if (expr == null) return const Text(figureError);
      final block = n.props['block'] != false;
      return Align(
          alignment: block ? Alignment.center : Alignment.centerLeft,
          child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: tex.Math.tex(expr,
                  mathStyle: block ? tex.MathStyle.display : tex.MathStyle.text,
                  textStyle: TextStyle(fontSize: 16, color: t.textPrimary),
                  settings: const tex.TexParserSettings(maxExpand: 128),
                  onErrorFallback: (_) => const Text(figureError))));
    case 'code':
      return AgentCodeBlock(n.str('source', n.text), language: n.str('lang'));
    default:
      return const Text(figureError);
  }
}

class _FigureTable extends StatefulWidget {
  const _FigureTable(
      {required this.columns, required this.rows, this.numeric = false});
  final List columns, rows;
  final bool numeric;
  @override
  State<_FigureTable> createState() => _FigureTableState();
}

// 宽表固定项目名，第二列起只绘制首列右侧的部分。沿用同一张 Table 计算行高。
class _ColumnClip extends CustomClipper<Rect> {
  _ColumnClip(this.position, this.before) : super(reclip: position);
  final ScrollPosition position;
  final double before;

  @override
  Rect getClip(Size size) => Rect.fromLTRB(
      (position.pixels - before).clamp(0.0, size.width),
      0,
      size.width,
      size.height);
  @override
  bool shouldReclip(_ColumnClip old) =>
      old.position != position || old.before != before;
}

class _FigureTableState extends State<_FigureTable> {
  static const _pageSize = 10;
  int first = 0;

  @override
  void didUpdateWidget(_FigureTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (first >= widget.rows.length ||
        !_sameValue(oldWidget.columns, widget.columns)) {
      first = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeTokens.of(context);
    final columns = widget.columns;
    final rows = widget.rows;
    final end = math.min(first + _pageSize, rows.length);
    TableRow line(List cells, bool head, double? pin) => TableRow(
            decoration: head ? BoxDecoration(color: t.surfaceMuted) : null,
            children: [
              for (final (index, cell) in cells.indexed)
                Builder(builder: (context) {
                  final content = Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 9),
                      child: Text(
                          cell == null ? '—' : figureDisplay(cell, digits: 6),
                          textAlign: widget.numeric && index > 0
                              ? TextAlign.end
                              : TextAlign.start,
                          style: TextStyle(
                              fontSize: 13.5,
                              height: 1.5,
                              fontWeight:
                                  head ? FontWeight.w600 : FontWeight.normal,
                              color: t.textPrimary)));
                  if (pin == null) return content;
                  final scroll =
                      Scrollable.of(context, axis: Axis.horizontal).position;
                  if (index == 0) {
                    return AnimatedBuilder(
                      animation: scroll,
                      builder: (_, child) => Transform.translate(
                          offset: Offset(scroll.pixels, 0), child: child),
                      child: content,
                    );
                  }
                  return ClipRect(
                    clipper: _ColumnClip(scroll, (index - 1) * pin),
                    child: content,
                  );
                })
            ]);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      LayoutBuilder(builder: (context, box) {
        final em = MediaQuery.textScalerOf(context).scale(13.5);
        final two = columns.length == 2;
        final width =
            math.max(box.maxWidth, columns.length * em * (two ? 5.6 : 5));
        final cellWidth = width / columns.length;
        final pin = width > box.maxWidth &&
                columns.length >= 3 &&
                box.maxWidth >= 2 * cellWidth
            ? cellWidth
            : null;
        return Column(mainAxisSize: MainAxisSize.min, children: [
          if (width > box.maxWidth)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text('共 ${columns.length} 列，左右滑动查看',
                  style: _fieldLabel(context)),
            ),
          SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                  width: width,
                  child: Table(
                      defaultVerticalAlignment:
                          TableCellVerticalAlignment.middle,
                      columnWidths: two
                          ? {
                              0: FixedColumnWidth(
                                  math.max(4.5 * em, width * .27))
                            }
                          : null,
                      border: TableBorder(
                          horizontalInside:
                              BorderSide(color: t.divider, width: .7)),
                      children: [
                        line(columns, true, pin),
                        for (final row in rows.getRange(first, end))
                          line(row, false, pin)
                      ]))),
        ]);
      }),
      if (rows.isEmpty)
        const Padding(padding: EdgeInsets.all(12), child: Text('暂无记录')),
      if (rows.length > _pageSize)
        Row(children: [
          IconButton(
              tooltip: '上一页',
              onPressed:
                  first == 0 ? null : () => setState(() => first -= _pageSize),
              icon: const Icon(Icons.chevron_left_rounded)),
          Expanded(
              child: Text('${first + 1}–$end / ${rows.length}',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: _secondary(context)))),
          IconButton(
              tooltip: '下一页',
              onPressed: end == rows.length
                  ? null
                  : () => setState(() => first += _pageSize),
              icon: const Icon(Icons.chevron_right_rounded)),
        ])
    ]);
  }
}
