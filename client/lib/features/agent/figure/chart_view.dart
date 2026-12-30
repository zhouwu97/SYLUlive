part of 'figure_view.dart';

Color _chartColor(BuildContext context, int index) => figureSeriesColor(
    const ['blue', 'orange', 'purple', 'teal', 'red', 'gray'][index],
    dark: AppThemeTokens.of(context).isDark);

/// 数据表和图上读数使用相同的精度和分组。
String chartReading(FigureChartData data, double? v) {
  if (v == null) return '—';
  final text = data.digits != null
      ? formatFigureNumber(v, digits: data.digits!)
      : v.abs() >= 1e15 || v != 0 && v.abs() < 1e-4
          ? v.toStringAsExponential(3)
          : figureDisplay(v, digits: 4);
  final dot = text.indexOf('.');
  final head = dot < 0 ? text : text.substring(0, dot);
  if (!RegExp(r'^-?\d{5,}$').hasMatch(head)) return text;
  final grouped = head.replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',');
  return dot < 0 ? grouped : '$grouped${text.substring(dot)}';
}

/// 刻度值用“万”“亿”缩写，读数仍给完整数值。
String _axisText(double v, double step) {
  if (v == 0) return '0';
  final a = v.abs();
  if (a >= 1e13 || a < 1e-4 || step < 1e-5) return v.toStringAsExponential(2);
  final (scale, tail) = a >= 1e8
      ? (1e8, '亿')
      : a >= 1e4
          ? (1e4, '万')
          : (1.0, '');
  // 2.5 × 10^k 比 2 × 10^k 多一位小数。
  final digits =
      (1 - (math.log(step / scale) / math.ln10 + 1e-9).floor()).clamp(0, 8);
  final text = (v / scale).toStringAsFixed(digits);
  final short =
      text.contains('.') ? text.replaceFirst(RegExp(r'\.?0+$'), '') : text;
  return '$short$tail';
}

typedef _Axis = ({double min, double max, double step});

_Axis _niceAxis(double lo, double hi) {
  if (lo == 0 && hi == 0) return (min: 0, max: 1, step: .25);
  if (hi - lo < lo.abs() * 1e-3) {
    final pad = lo.abs() * .05;
    lo = lo > 0 ? math.max(0, lo - pad) : lo - pad;
    hi += pad;
  }
  final raw = (hi - lo) / 4;
  final base = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
  final factor = const [
    1,
    2,
    2.5,
    5,
    10,
  ].firstWhere((f) => f * base >= raw * .999, orElse: () => 10);
  final step = base * factor;
  return (
    min: (lo / step + 1e-9).floor() * step,
    max: (hi / step - 1e-9).ceil() * step,
    step: step,
  );
}

class _Chart extends StatefulWidget {
  const _Chart(this.data, {required this.locked});
  final FigureChartData data;
  final bool locked;

  @override
  State<_Chart> createState() => _ChartState();
}

class _ChartState extends State<_Chart> {
  int? selected;
  bool table = false;
  _ChartLayout? _layout;
  FigureChartData get data => widget.data;

  @override
  void didUpdateWidget(_Chart oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.data;
    if (old != data) _layout = null;
    if (widget.locked ||
        !_sameValue(old.labels, data.labels) ||
        old.round != data.round) {
      selected = null;
      if (widget.locked) table = false;
    }
  }

  String number(double? v) => chartReading(data, v);

  String reading(double? v) =>
      v == null || data.unit.isEmpty ? number(v) : '${number(v)} ${data.unit}';

  void _select(int? i) {
    if (i == selected) return;
    if (i != null) HapticFeedback.selectionClick();
    setState(() => selected = i);
  }

  Widget _swatch(Color color) => Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(3),
        ),
      );

  Widget _header(BuildContext context) {
    final toggle = widget.locked ? null : () => setState(() => table = !table);
    final note = TextStyle(
      fontSize: 12.5,
      fontWeight: FontWeight.w400,
      color: _secondary(context),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 3),
            child: _inlineLegend
                ? _legend(context)
                : data.title.isEmpty
                    ? Text(
                        data.unit.isEmpty ? '' : '单位 ${data.unit}',
                        style: note,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      )
                    : Text.rich(
                        TextSpan(
                          text: data.title,
                          children: [
                            if (data.unit.isNotEmpty)
                              TextSpan(text: '  ${data.unit}', style: note),
                          ],
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15.5,
                          height: 1.35,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
          ),
        ),
        if (widget.locked || !TickerMode.valuesOf(context).enabled)
          const SizedBox.square(dimension: 48)
        else
          IconButton(
            tooltip: table ? '看图表' : '看表格',
            onPressed: toggle,
            icon: Icon(
                table ? Icons.bar_chart_rounded : Icons.table_rows_outlined,
                size: 20,
                color: _secondary(context)),
          ),
      ],
    );
  }

  bool get _inlineLegend =>
      !table && !data.round && data.title.isEmpty && data.unit.isEmpty;

  /// 图例和读数共用一处。读数按可用宽度换行，避免窄屏上省略单位和小数。
  Widget _legend(BuildContext context) {
    final quiet =
        TextStyle(fontSize: 12.5, height: 1.5, color: _secondary(context));
    final i = selected;
    if (data.series.length == 1 && i == null) {
      final label = data.series.single.label;
      return Wrap(
        spacing: 10,
        children: [
          if (widget.locked || label != '数值' && label != data.unit)
            Text(label, style: quiet),
          if (!widget.locked)
            Text(data.type == 'radar' ? '点按查看数值' : '点按或横滑查看数值', style: quiet),
        ],
      );
    }
    return Wrap(
      spacing: 14,
      runSpacing: 3,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (i != null)
          Text(
            data.labels[i],
            style: const TextStyle(
              fontSize: 12.5,
              height: 1.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        for (final (j, s) in data.series.indexed)
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 5,
            children: [
              _swatch(_chartColor(context, j)),
              Flexible(
                child: Text(
                  s.label,
                  style: quiet,
                  maxLines: i == null ? 2 : null,
                  overflow: i == null ? TextOverflow.ellipsis : null,
                ),
              ),
              if (i != null)
                Flexible(
                  flex: 2,
                  child: Text(
                    reading(s.values[i]),
                    style: quiet.copyWith(
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: AppThemeTokens.of(context).textPrimary,
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Widget _table() => _FigureTable(
        columns: [
          switch (data.axisLabel) {
            'name' => '名称',
            'date' => '日期',
            'category' => '类别',
            _ => data.axisLabel,
          },
          for (final s in data.series) s.label
        ],
        rows: [
          for (final (i, label) in data.labels.indexed)
            [label, for (final s in data.series) number(s.values[i])],
        ],
        numeric: true,
      );

  Widget _grow(BuildContext context, Widget Function(double) draw) {
    if (widget.locked || MediaQuery.disableAnimationsOf(context)) {
      return draw(1);
    }
    // 分享时绘制最终图形，避免用户在入场动效中点分享得到半截柱形或曲线。
    final animate = TickerMode.valuesOf(context).enabled;
    return TweenAnimationBuilder<double>(
      key: ValueKey(data.type),
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 360),
      curve: Curves.easeOutCubic,
      builder: (_, v, __) => draw(animate ? v : 1),
    );
  }

  Widget _round(BuildContext context) {
    final values = [for (final v in data.series.single.values) v ?? 0.0];
    final total = values.fold<double>(0, (a, b) => a + b);
    final colors = [
      for (var i = 0; i < values.length; i++) _chartColor(context, i),
    ];
    String share(double v) {
      final percent = v / total * 100;
      if (percent < .05) return '<0.1%';
      if (values.length > 1 && percent >= 99.95) return '>99.9%';
      return '${figureDisplay(percent, digits: 1)}%';
    }

    final i = selected;

    Widget center(double size) => SizedBox.square(
          dimension: size,
          child: Center(
            child: SizedBox(
              width: size * .52,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      i == null ? number(total) : share(values[i]),
                      style: const TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  Text(
                    i == null
                        ? '合计${data.unit.isEmpty ? '' : ' ${data.unit}'}'
                        : data.labels[i],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        TextStyle(fontSize: 11.5, color: _secondary(context)),
                  ),
                ],
              ),
            ),
          ),
        );

    void tap(TapUpDetails e, double size) {
      final p = e.localPosition - Offset(size / 2, size / 2);
      if (p.distance > size / 2 + 6) return;
      if (data.type == 'donut' && p.distance < (size / 2 - 3) * .62) return;
      final turn = (math.atan2(p.dy, p.dx) + math.pi / 2) % (2 * math.pi);
      var end = 0.0;
      for (final (j, v) in values.indexed) {
        end += v / total * 2 * math.pi;
        if (turn <= end) return _select(j == selected ? null : j);
      }
    }

    Widget ring(double size) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: widget.locked ? null : (e) => tap(e, size),
          child: _grow(
              context,
              (progress) => CustomPaint(
                    size: Size.square(size),
                    painter: _RingPainter(
                      values: values,
                      total: total,
                      colors: colors,
                      hole: data.type == 'donut' ? .62 : 0,
                      selected: i,
                      progress: progress,
                    ),
                    child: data.type == 'donut' ? center(size) : null,
                  )),
        );

    Widget row(int j) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.locked ? null : () => _select(j == selected ? null : j),
          child: AnimatedOpacity(
            opacity: i == null || i == j ? 1 : .45,
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 160),
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                spacing: 8,
                children: [
                  _swatch(colors[j]),
                  Expanded(
                    flex: 2,
                    child: Text(
                      data.labels[j],
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.5, height: 1.35),
                    ),
                  ),
                  Expanded(
                    flex: 2,
                    child: FittedBox(
                      alignment: Alignment.centerRight,
                      fit: BoxFit.scaleDown,
                      child: Text(
                        number(values[j]),
                        textAlign: TextAlign.end,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                  // 百分比单独占一列，位数不同时数值也能右对齐。
                  Expanded(
                    flex: 2,
                    child: FittedBox(
                      alignment: Alignment.centerRight,
                      fit: BoxFit.scaleDown,
                      child: Text(
                        share(values[j]),
                        textAlign: TextAlign.end,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: _secondary(context),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );

    final legend = Column(
      mainAxisSize: MainAxisSize.min,
      children: [for (var j = 0; j < values.length; j++) row(j)],
    );
    return LayoutBuilder(
      builder: (context, box) {
        final narrow =
            box.maxWidth < MediaQuery.textScalerOf(context).scale(320) ||
                values.any((value) => number(value).length > 5);
        if (narrow) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 12,
            children: [ring(math.min(150, box.maxWidth)), legend],
          );
        }
        return Row(
          spacing: 18,
          children: [
            ring((box.maxWidth * .38).clamp(108, 150)),
            Expanded(child: legend),
          ],
        );
      },
    );
  }

  Widget _plot(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth.isFinite ? box.maxWidth : 320.0;
        final scaler = MediaQuery.textScalerOf(context);
        final style = DefaultTextStyle.of(context).style.copyWith(
          fontSize: 11,
          height: 1.2,
          color: _secondary(context),
          fontWeight: FontWeight.w400,
          fontFeatures: const [FontFeature.tabularFigures()],
        );
        // 拖动只改变选中行，复用刻度、排版和路径。
        if (_layout?.size.width != width ||
            _layout?.scaler != scaler ||
            _layout?.style != style) {
          _layout = _ChartLayout(
            data,
            width: width,
            scaler: scaler,
            style: style,
          );
        }
        final layout = _layout!;
        final colors = [
          for (var i = 0; i < data.series.length; i++) _chartColor(context, i),
        ];
        final drag = !widget.locked && data.type != 'radar';
        void pick(Offset p) => _select(layout.hit(p));
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: widget.locked
              ? null
              : (e) {
                  final i = layout.hit(e.localPosition);
                  _select(i == selected ? null : i);
                },
          onHorizontalDragStart: drag ? (e) => pick(e.localPosition) : null,
          onHorizontalDragUpdate: drag ? (e) => pick(e.localPosition) : null,
          child: _grow(
              context,
              (progress) => CustomPaint(
                    size: layout.size,
                    painter: _ChartPainter(
                      layout,
                      colors: colors,
                      ink: AppThemeTokens.of(context).textPrimary,
                      selected: selected,
                      progress: progress,
                    ),
                  )),
        );
      },
    );
  }

  String get _semantics {
    const names = {
      'bar': '柱状图',
      'line': '折线图',
      'area': '面积图',
      'pie': '饼图',
      'donut': '环形图',
      'radar': '雷达图',
    };
    String describe(FigureChartSeries s) {
      final items = [
        for (final (i, v) in s.values.take(12).indexed)
          '${data.labels[i]} ${reading(v)}',
      ].join('，');
      final more = s.values.length > 12 ? '，共 ${s.values.length} 项' : '';
      return '${s.label}：$items$more';
    }

    return [
      '${names[data.type]} ${data.title}'.trim(),
      ...data.series.map(describe),
    ].join('。');
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _header(context),
          if (!table && !data.round && !_inlineLegend) ...[
            _legend(context),
            const SizedBox(height: 8),
          ] else
            const SizedBox(height: 6),
          if (table)
            _table()
          else
            Semantics(
              label: _semantics,
              excludeSemantics: true,
              child: data.round ? _round(context) : _plot(context),
            ),
        ],
      );
}
