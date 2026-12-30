part of 'figure_view.dart';

typedef _BarSeries = ({String name, Color color, List<num> values});

// 点击只展开本地读数，既不写入图解状态，也不改变柱子的量程。
class _GroupedBars extends StatefulWidget {
  const _GroupedBars(this.node);
  final FigureNode node;

  @override
  State<_GroupedBars> createState() => _GroupedBarsState();
}

class _GroupedBarsState extends State<_GroupedBars> {
  int? selected;
  FigureNode get node => widget.node;

  @override
  void didUpdateWidget(_GroupedBars oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_sameValue(oldWidget.node.props['labels'], node.props['labels'])) {
      selected = null;
    }
  }

  String reading(num value, {bool axis = false}) {
    final unit = node.str('unit');
    final digits = node.props['digits'];
    final text = !axis && digits is num
        ? formatFigureNumber(value.toDouble(), digits: digits.toInt())
        : value > 1e12 || value > 0 && value < .001
            ? value.toStringAsExponential(3)
            : figureDisplay(value, digits: 4);
    return unit.isEmpty ? text : '$text $unit';
  }

  // 未指定量程时从零起，选取能容纳最大值的四格整刻度。
  double ceiling(List<_BarSeries> rows) {
    if (node.props['max'] case final num max) return max.toDouble();
    final peak = rows.expand((r) => r.values).reduce(math.max).toDouble();
    if (peak == 0) return 1;
    final step = peak / 4;
    if (step == 0) return peak;
    final base = math.pow(10, (math.log(step) / math.ln10).floor()).toDouble();
    for (final factor in [1, 2, 2.5, 3, 4, 5, 6, 8, 10]) {
      final top = base * factor * 4;
      if (top.isFinite && top >= peak) return top;
    }
    return peak;
  }

  Widget dot(Color color) => Container(
        height: 9,
        width: 9,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      );

  Widget seriesLabel(_BarSeries row, [int? index]) => Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          dot(row.color),
          Flexible(
            fit: index == null ? FlexFit.loose : FlexFit.tight,
            child: Text(row.name, style: const TextStyle(fontSize: 12.5)),
          ),
          if (index != null)
            Expanded(
              child: Text(
                reading(row.values[index]),
                textAlign: TextAlign.end,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
        ],
      );

  Widget tooltip(List<_BarSeries> rows, String name, int index) {
    final tokens = AppThemeTokens.of(context);
    return Container(
      decoration: BoxDecoration(
        color: tokens.card,
        border: Border.all(color: tokens.divider),
        borderRadius: BorderRadius.circular(10),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      child: IntrinsicWidth(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            Text(
              name,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
            for (final row in rows) seriesLabel(row, index),
          ],
        ),
      ),
    );
  }

  Widget group(
    int i,
    String name,
    List<_BarSeries> rows,
    double top,
    double width,
    double height,
  ) {
    final active = selected == null || i == selected;
    final values = [for (final r in rows) '${r.name} ${reading(r.values[i])}'];
    return SizedBox(
      width: width,
      child: Semantics(
        button: true,
        selected: selected == i,
        label: '$name，${values.join("，")}',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => selected = selected == i ? null : i),
          child: ExcludeSemantics(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: height,
                  width: width * .86,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    spacing: 3,
                    children: [
                      for (final r in rows)
                        Expanded(
                          child: Container(
                            height: height * (r.values[i] / top),
                            decoration: BoxDecoration(
                              color: r.color.withValues(
                                alpha: active ? .88 : .36,
                              ),
                              borderRadius: BorderRadius.circular(5),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
                  child: Text(
                    name,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 12.5, height: 1.35),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final labels = (node.props['labels'] as List).cast<String>();
    final series = node.props['series'] as List;
    const palette = ['gray', 'blue', 'purple', 'teal'];
    final rows = <_BarSeries>[
      for (final (i, s) in series.indexed)
        (
          name: s['label'] as String,
          values: (s['values'] as List).cast<num>(),
          color: _color(context, s['color']) ??
              figureSeriesColor(
                series.length == 1 ? 'blue' : palette[i],
                dark: tokens.isDark,
              ),
        ),
    ];
    final top = ceiling(rows);
    final ticks = [
      for (var i = 4; i >= 0; i--) reading(top * (i / 4), axis: true),
    ];
    final index = selected;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 10,
      children: [
        if (node.str('title').isNotEmpty)
          Text(
            node.str('title'),
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5),
          ),
        LayoutBuilder(
          builder: (context, box) {
            final scaler = MediaQuery.textScalerOf(context);
            final style = DefaultTextStyle.of(
              context,
            ).style.copyWith(
                color: _secondary(context), fontSize: 12, height: 1.3);
            var axisWidth = 0.0, line = 0.0;
            for (final text in ticks) {
              final painter = TextPainter(
                text: TextSpan(text: text, style: style),
                textDirection: TextDirection.ltr,
                textScaler: scaler,
              )..layout(maxWidth: box.maxWidth * .32);
              axisWidth = math.max(axisWidth, painter.width);
              line = math.max(line, painter.height);
              painter.dispose();
            }
            final height = math.max(176.0, 4 * (line + 6));
            final gap = math.min(8.0, box.maxWidth * .05);
            final width = math.max(
              68.0,
              (box.maxWidth - axisWidth - gap) / labels.length,
            );
            final chart = Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: gap,
              children: [
                SizedBox(
                  width: axisWidth,
                  height: height + line,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      for (final text in ticks)
                        SizedBox(
                          height: line,
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: Text(
                              text,
                              textAlign: TextAlign.end,
                              style: style,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(top: line / 2),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Stack(
                        children: [
                          CustomPaint(
                            size: Size(width * labels.length, height),
                            painter: _BarGrid(tokens.divider),
                          ),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (final (i, name) in labels.indexed)
                                group(i, name, rows, top, width, height),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
            if (index == null) return chart;
            final bubble = tooltip(rows, labels[index], index);
            // 宽列名、大字号时把读数放在图下，不裁字或阻挡其他组的点按。
            if (box.maxWidth < 260 ||
                scaler.scale(13) > 17 ||
                rows.length > 3 ||
                labels[index].length > 16 ||
                rows.any(
                  (r) =>
                      r.name.length > 8 || reading(r.values[index]).length > 10,
                )) {
              return Column(children: [chart, bubble]);
            }
            return Stack(
              children: [
                chart,
                Positioned(
                  top: line / 2 + 10,
                  left: axisWidth + gap,
                  right: 4,
                  child: IgnorePointer(
                    child: Align(
                      alignment: index * 2 < labels.length
                          ? Alignment.topRight
                          : Alignment.topLeft,
                      child: bubble,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 18,
          runSpacing: 6,
          children: [for (final r in rows) seriesLabel(r)],
        ),
      ],
    );
  }
}

class _BarGrid extends CustomPainter {
  const _BarGrid(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = color
      ..strokeWidth = .7;
    for (var i = 0; i <= 4; i++) {
      final y = size.height * i / 4;
      for (var x = 0.0; x < size.width; x += 6) {
        canvas.drawLine(
          Offset(x, y),
          Offset(math.min(size.width, x + 3), y),
          pen,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_BarGrid oldDelegate) => color != oldDelegate.color;
}
