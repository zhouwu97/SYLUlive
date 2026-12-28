part of 'figure_view.dart';

class _DonutChartPainter extends CustomPainter {
  const _DonutChartPainter({
    required this.values,
    required this.trackColor,
    required this.strokeWidth,
  });

  final List<(double, Color)> values;
  final Color trackColor;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..color = trackColor;
    canvas.drawCircle(center, radius, trackPaint);

    final total = values.fold<double>(0.0, (sum, e) => sum + e.$1);
    if (total <= 0) return;

    var startAngle = -math.pi / 2;
    for (final (v, color) in values) {
      if (v <= 0) continue;
      final sweep = (v / total) * math.pi * 2;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.butt
        ..color = color;
      canvas.drawArc(rect, startAngle, sweep, false, paint);
      startAngle += sweep;
    }
  }

  @override
  bool shouldRepaint(_DonutChartPainter old) =>
      old.values != values ||
      old.trackColor != trackColor ||
      old.strokeWidth != strokeWidth;
}

Widget _seriesChart(
    BuildContext context, FigureNode n, String Function(Object?) reading) {
  final t = AppThemeTokens.of(context);
  final data = (n.props['series'] as List).cast<Map>().toList();
  if (n.props['ranked'] == true) {
    data.sort((a, b) => (b['value'] as num).compareTo(a['value']));
  }
  const palette = ['blue', 'purple', 'teal', 'orange', 'red', 'gray'];
  final values = [
    for (final (i, item) in data.indexed)
      (
        (item['value'] as num).toDouble(),
        figureSeriesColor(
            item['color'] is String
                ? item['color']
                : palette[i % palette.length],
            dark: t.isDark)
      )
  ];
  final total = values.fold(0.0, (sum, item) => sum + item.$1);
  final max = (n.props['max'] as num?)?.toDouble() ??
      values.map((e) => e.$1).reduce(math.max);
  final donut = n.type == 'donut_chart';
  final legend = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        for (final (i, (value, color)) in values.indexed) ...[
          Row(children: [
            if (donut) ...[
              DecoratedBox(
                  decoration:
                      BoxDecoration(color: color, shape: BoxShape.circle),
                  child: const SizedBox.square(dimension: 10)),
              const SizedBox(width: 7)
            ],
            Expanded(child: Text(data[i]['label'])),
            const SizedBox(width: 6),
            Flexible(
                child: Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                        n.props['percent'] == true && total > 0
                            ? '${figureDisplay(100 * value / total, digits: 1)}%'
                            : reading(value),
                        style: const TextStyle(fontWeight: FontWeight.w600))))
          ]),
          if (!donut)
            LinearProgressIndicator(
                value: max > 0 ? value / max : 0,
                color: color,
                backgroundColor: t.surfaceMuted,
                minHeight: 10,
                borderRadius: BorderRadius.circular(5)),
        ]
      ]);
  if (!donut) {
    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          if (n.str('title').isNotEmpty)
            Text(n.str('title'),
                style: const TextStyle(fontWeight: FontWeight.w600)),
          legend
        ]);
  }
  final ring = SizedBox.square(
      dimension: 116,
      child: CustomPaint(
          painter: _DonutChartPainter(
              values: values, trackColor: t.surfaceMuted, strokeWidth: 14),
          child: Padding(
              padding: const EdgeInsets.all(20),
              child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(figureDisplay(n.props['center'] ?? total),
                        style: const TextStyle(
                            fontSize: 21, fontWeight: FontWeight.bold)),
                    if (n.str('centerLabel').isNotEmpty)
                      Text(n.str('centerLabel'),
                          style: TextStyle(
                              color: _secondary(context), fontSize: 12))
                  ])))));
  return LayoutBuilder(
      builder: (c, box) =>
          box.maxWidth >= 132 + MediaQuery.textScalerOf(c).scale(125)
              ? Row(spacing: 16, children: [ring, Expanded(child: legend)])
              : Column(spacing: 14, children: [ring, legend]));
}
