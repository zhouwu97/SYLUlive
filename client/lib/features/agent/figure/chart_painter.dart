part of 'figure_view.dart';

/// 断开处重新起笔。插值只参与轮廓，不作为可选的采样点。
class _LineLayer {
  final line = Path(), fill = Path();
  final markers = <({int index, Offset point, bool edge})>[];

  void addRun(List<Offset> top, List<Offset> base) {
    if (top.length < 2) return;
    line.addPolygon(top, false);
    if (base.isNotEmpty) fill.addPolygon([...top, ...base.reversed], true);
  }
}

typedef _Knot = ({double x, int? index, List<double?> values});

/// 坐标、刻度和命中共用一份排版，绘制与点按不会错位。
class _ChartLayout {
  _ChartLayout(
    this.data, {
    required double width,
    required this.scaler,
    required this.style,
  }) {
    // 值域两端可能接近浮点上限，先换算坐标单位，读数仍用原值。
    final peak = data.series
        .expand((s) => s.values)
        .nonNulls
        .fold<double>(0, (a, b) => math.max(a, b.abs()));
    final extent = math.max(
      peak,
      math.max(data.range?.$1.abs() ?? 0.0, data.range?.$2.abs() ?? 0.0),
    );
    scale = extent > 1e280 || extent > 0 && extent < 1e-280 ? extent : 1;
    if (data.type == 'radar') {
      final labelSpace = text('数\n值', lines: 2).height;
      size = Size(width, data.height + math.max(36, labelSpace * 2));
      area = Offset.zero & size;
      axis = _niceAxis(0, math.max(peak, data.range?.$2 ?? 0.0) / scale);
      return;
    }
    axis = _range();
    final rows = ((axis.max - axis.min) / axis.step).round();
    for (var i = 0; i <= rows; i++) {
      final raw = axis.min + i * axis.step;
      final v = raw.abs() < axis.step * 1e-6 ? 0.0 : raw;
      final original = v * scale;
      if (!original.isFinite || v != 0 && original == 0) continue;
      final label = _axisText(original, axis.step * scale);
      if (ticks.isNotEmpty && ticks.last.$2.text?.toPlainText() == label) {
        continue;
      }
      ticks.add((v, text(label, max: math.max(20.0, width * .42))));
    }
    final gutter = ticks.map((t) => t.$2.width).reduce(math.max) + 8;
    final top = ticks.first.$2.height / 2 + 2;
    area = Rect.fromLTRB(
      gutter,
      top,
      math.max(gutter + 16, width - 4),
      top + data.height,
    );
    final names = data.labels;
    final cell = area.width / names.length;
    // 按实际落点留间距。首尾文字会向图内移动，不能只比较采样点间距。
    final wrap = names.length <= 8 && cell >= scaler.scale(22);
    final limit = wrap
        ? math.max(12.0, cell - 6)
        : math.min(area.width, scaler.scale(100));
    var bottom = 0.0;
    var next = 0.0, candidate = 0.0;
    for (var i = 0; i < names.length; i++) {
      if (x(i) < candidate) continue;
      final painter = text(names[i], max: limit, lines: wrap ? 2 : 1);
      final left = (x(i) - painter.width / 2)
          .clamp(
            math.max(0.0, area.left - 4),
            math.max(area.left, width - painter.width),
          )
          .toDouble();
      if (left < next ||
          i > 0 && i < names.length - 1 && x(i) + painter.width / 2 > width) {
        candidate = next + painter.width / 2;
        painter.dispose();
        continue;
      }
      captions.add((left, painter));
      next = left + painter.width + (wrap ? 5 : 7);
      // 密集序列无需给两次标注之间的每个点创建 TextPainter。
      candidate = next + painter.width / 2;
      bottom = math.max(bottom, painter.height);
    }
    size = Size(width, area.bottom + bottom + 8);
  }

  final FigureChartData data;
  final TextScaler scaler;
  final TextStyle style;
  late final double scale;
  late final Size size;
  late final Rect area;
  late final _Axis axis;
  final ticks = <(double, TextPainter)>[];
  final captions = <(double, TextPainter)>[];

  bool get bars => data.type == 'bar';

  TextPainter text(String s, {double? max, int lines = 1}) => TextPainter(
        text: TextSpan(text: s, style: style),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
        textScaler: scaler,
        maxLines: lines,
        ellipsis: '…',
      )..layout(maxWidth: max ?? double.infinity);

  _Axis _range() {
    var lo = double.infinity, hi = double.negativeInfinity;
    if (data.stacked) {
      for (var i = 0; i < data.labels.length; i++) {
        var up = 0.0, down = 0.0;
        for (final s in data.series) {
          final raw = s.values[i];
          if (raw == null) {
            if (data.type == 'area') break;
            continue;
          }
          final v = raw / scale;
          v >= 0 ? up += v : down += v;
        }
        hi = math.max(hi, up);
        lo = math.min(lo, down);
      }
    } else {
      for (final v in data.series.expand((s) => s.values).nonNulls) {
        lo = math.min(lo, v / scale);
        hi = math.max(hi, v / scale);
      }
    }
    final length = data.type != 'line';
    if (data.range case (final a, final b)) {
      // 显式范围也要容纳全部数据，柱与面积的负数系列必须包含零线。
      lo = math.min(lo, a / scale);
      hi = math.max(hi, b / scale);
      if (!length) return _niceAxis(lo, hi);
    }
    // 柱与面积用长度表示大小，必须从零起。折线只在起伏太小时放大量程。
    if (length || lo >= 0 && lo < (hi - lo) * 1.5) {
      lo = math.min(lo, 0);
      hi = math.max(hi, 0);
    }
    return _niceAxis(lo, hi);
  }

  double get slot => area.width / data.labels.length;
  bool get _slotted => bars || data.labels.length == 1;
  double x(int i) => _slotted
      ? area.left + slot * (i + .5)
      : area.left + 6 + (area.width - 12) * i / (data.labels.length - 1);
  double y(double v) =>
      area.bottom - (v - axis.min) / (axis.max - axis.min) * area.height;

  // 每组过零都会改变上方各组的底边斜率。先插入共同的转折点，
  // 再沿正、负两侧独立描边，避免一条色带穿过其他系列。
  Iterable<_Knot> _knots() sync* {
    List<double?>? previous;
    for (var i = 0; i < data.labels.length; i++) {
      final values = <double?>[];
      var known = true;
      for (final s in data.series) {
        final raw = s.values[i];
        // 底数缺失时，依赖它的累计高度也未知。读数与表格仍取原数据。
        if (data.stacked && raw == null) known = false;
        values.add(known && raw != null ? raw / scale : null);
      }
      if (data.stacked && previous != null) {
        final left = previous;
        final crossings = <int, double>{};
        for (final (j, b) in values.indexed) {
          final a = left[j];
          if (a == null ||
              b == null ||
              a == 0 ||
              b == 0 ||
              (a < 0) == (b < 0)) {
            continue;
          }
          crossings[j] = a.abs() / (a.abs() + b.abs());
        }
        for (final t in crossings.values.toSet().toList()..sort()) {
          yield (
            x: x(i - 1) + (x(i) - x(i - 1)) * t,
            index: null,
            values: [
              for (final (j, b) in values.indexed)
                left[j] == null || b == null
                    ? null
                    : crossings[j] == t
                        ? 0.0
                        : left[j]! * (1 - t) + b * t,
            ],
          );
        }
      }
      yield (x: x(i), index: i, values: values);
      previous = values;
    }
  }

  // 路径只随布局和数据变化，生长动画每帧仅改变裁切范围。
  late final layers = _lineLayers();

  List<_LineLayer> _lineLayers() {
    final knots = _knots().toList();
    final layers = <_LineLayer>[];
    for (var j = 0; j < data.series.length; j++) {
      final layer = _LineLayer();
      layers.add(layer);
      for (final negative in [false, if (data.stacked) true]) {
        final top = <Offset>[], base = <Offset>[];
        void flush() {
          layer.addRun(top, base);
          top.clear();
          base.clear();
        }

        for (final (k, knot) in knots.indexed) {
          final v = knot.values[j];
          if (v == null || data.stacked && v != 0 && (v < 0) != negative) {
            flush();
            continue;
          }
          final left = k > 0 ? knots[k - 1].values[j] : null;
          final right = k + 1 < knots.length ? knots[k + 1].values[j] : null;
          var floor = 0.0;
          if (data.stacked) {
            if (v == 0) {
              // 零厚度的端点只收拢相邻色带，不在另一侧补出整段折线。
              final up = (left ?? 0) > 0 || (right ?? 0) > 0;
              final down = (left ?? 0) < 0 || (right ?? 0) < 0;
              if (negative ? !down : !up && down) {
                flush();
                continue;
              }
            }
            for (var m = 0; m < j; m++) {
              final lower = knot.values[m]!;
              if ((lower < 0) == negative) floor += lower;
            }
          }
          final p = Offset(knot.x, y(floor + v));
          top.add(p);
          if (data.type == 'area') base.add(Offset(knot.x, y(floor)));
          if (knot.index case final index?) {
            final edge = (k > 0 && left == null) ||
                (k + 1 < knots.length && right == null) ||
                knots.length == 1;
            layer.markers.add((index: index, point: p, edge: edge));
          }
        }
        flush();
      }
    }
    return layers;
  }

  // 雷达图中心、半径与各轴方向。
  Offset get center => Offset(size.width / 2, size.height / 2);
  double get radius =>
      math.max(30, math.min(size.width / 2 - 66, size.height / 2 - 28));
  Offset ray(int i) =>
      Offset.fromDirection(-math.pi / 2 + 2 * math.pi * i / data.labels.length);

  int? hit(Offset p) {
    final n = data.labels.length;
    if (data.type == 'radar') {
      final d = p - center;
      if (d.distance < 6) return null;
      final turn = (d.direction + math.pi / 2) % (2 * math.pi);
      return (turn / (2 * math.pi) * n).round() % n;
    }
    final raw = _slotted
        ? (p.dx - area.left) / slot - .5
        : (p.dx - area.left - 6) / (area.width - 12) * (n - 1);
    return raw.round().clamp(0, n - 1);
  }
}

class _ChartPainter extends CustomPainter {
  _ChartPainter(
    this.at, {
    required this.colors,
    required this.ink,
    required this.selected,
    required this.progress,
  });
  final _ChartLayout at;
  final List<Color> colors;
  final Color ink;
  final int? selected;
  final double progress;
  FigureChartData get data => at.data;

  Paint _hair(double alpha, [double width = .8]) => Paint()
    ..color = ink.withValues(alpha: alpha)
    ..style = PaintingStyle.stroke
    ..strokeWidth = width;

  // 标记外圈直接擦出底色，图可以放在任意背景上。
  void _dot(Canvas canvas, Offset p, Color color, double r) => canvas
    ..drawCircle(p, r + 2, Paint()..blendMode = BlendMode.clear)
    ..drawCircle(p, r, Paint()..color = color);

  @override
  void paint(Canvas canvas, Size size) {
    if (data.type == 'radar') return _radar(canvas, size);
    final area = at.area;
    for (final (v, label) in at.ticks) {
      final y = at.y(v);
      canvas.drawLine(
        Offset(area.left, y),
        Offset(area.right, y),
        v == 0 && at.axis.min < 0 ? _hair(.42, 1) : _hair(.1),
      );
      label.paint(
        canvas,
        Offset(area.left - 8 - label.width, y - label.height / 2),
      );
    }
    for (final (x, label) in at.captions) {
      label.paint(canvas, Offset(x, area.bottom + 6));
    }
    final i = selected;
    if (i != null && !at.bars) {
      canvas.drawLine(
        Offset(at.x(i), area.top),
        Offset(at.x(i), area.bottom),
        _hair(.35, 1),
      );
    }
    final room = area.inflate(7);
    canvas.saveLayer(room, Paint());
    if (at.bars) {
      _bars(canvas);
    } else {
      canvas.clipRect(
        Rect.fromLTRB(
          room.left,
          room.top,
          room.left + room.width * progress,
          room.bottom,
        ),
      );
      _lines(canvas);
    }
    canvas.restore();
  }

  void _bars(Canvas canvas) {
    final groups = data.stacked ? 1 : data.series.length;
    final room = at.slot * (at.slot > 24 ? .66 : .78);
    final gap = groups > 1 && room / groups > 6 ? 2.0 : 0.0;
    final width = math.min(26.0, (room - gap * (groups - 1)) / groups);
    final zero = at.y(0.0.clamp(at.axis.min, at.axis.max));
    double lift(double v) => zero + (at.y(v) - zero) * progress;
    for (var i = 0; i < data.labels.length; i++) {
      final fade = selected == null || selected == i ? 1.0 : .32;
      final left = at.x(i) - (width * groups + gap * (groups - 1)) / 2;
      final lastUp = data.series.lastIndexWhere((s) => (s.values[i] ?? 0) > 0);
      final lastDown = data.series.lastIndexWhere(
        (s) => (s.values[i] ?? 0) < 0,
      );
      var up = 0.0, down = 0.0;
      for (final (j, s) in data.series.indexed) {
        final raw = s.values[i];
        if (raw == null || raw == 0) continue;
        final v = raw / at.scale;
        final from = !data.stacked
            ? 0.0
            : v > 0
                ? up
                : down;
        if (data.stacked) v > 0 ? up += v : down += v;
        var a = lift(from);
        final b = lift(from + v);
        // 堆叠段之间留出底色缝，柱脚仍贴在零线上。
        if (from != 0 && (a - b).abs() > 3) a += v > 0 ? -1.5 : 1.5;
        final x = data.stacked ? left : left + j * (width + gap);
        final rect = Rect.fromLTRB(
          x,
          math.min(a, b),
          x + width,
          math.max(a, b),
        );
        final tip = !data.stacked || j == (v > 0 ? lastUp : lastDown);
        final r = tip
            ? Radius.circular(math.min(4, math.min(width / 2, rect.height)))
            : Radius.zero;
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            rect,
            topLeft: v > 0 ? r : Radius.zero,
            topRight: v > 0 ? r : Radius.zero,
            bottomLeft: v < 0 ? r : Radius.zero,
            bottomRight: v < 0 ? r : Radius.zero,
          ),
          Paint()..color = colors[j].withValues(alpha: fade),
        );
      }
    }
  }

  void _lines(Canvas canvas) {
    if (data.type == 'area') {
      for (final (j, layer) in at.layers.indexed) {
        final fill = Paint();
        if (data.stacked) {
          fill.color = colors[j].withValues(alpha: .5);
        } else {
          fill.shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              colors[j].withValues(alpha: .3),
              colors[j].withValues(alpha: .04),
            ],
          ).createShader(at.area);
        }
        canvas.drawPath(layer.fill, fill);
      }
    }
    final n = data.labels.length;
    final dots = n <= 14 && at.area.width / n > 14;
    for (final (j, layer) in at.layers.indexed) {
      final pen = Paint()
        ..color = colors[j]
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round;
      canvas.drawPath(layer.line, pen);
      for (final marker in layer.markers) {
        final chosen = marker.index == selected;
        if (chosen || dots || marker.edge) {
          _dot(canvas, marker.point, colors[j], chosen ? 4.5 : 3);
        }
      }
    }
  }

  void _radar(Canvas canvas, Size size) {
    final n = data.labels.length, c = at.center, r = at.radius;
    for (var k = 1; k <= 4; k++) {
      canvas.drawPath(
        Path()
          ..addPolygon([
            for (var i = 0; i < n; i++) c + at.ray(i) * (r * k / 4),
          ], true),
        _hair(.13),
      );
    }
    for (var i = 0; i < n; i++) {
      final ray = at.ray(i);
      canvas.drawLine(
        c,
        c + ray * r,
        selected == i ? _hair(.5, 1.2) : _hair(.13),
      );
      final label = at.text(data.labels[i], max: 58, lines: 2);
      final p = c + ray * (r + 10);
      label.paint(
        canvas,
        Offset(
          (p.dx + (ray.dx - 1) * label.width / 2).clamp(
            0.0,
            math.max(0.0, size.width - label.width),
          ),
          (p.dy + (ray.dy - 1) * label.height / 2).clamp(
            0.0,
            math.max(0.0, size.height - label.height),
          ),
        ),
      );
      label.dispose();
    }
    canvas.saveLayer(Offset.zero & size, Paint());
    for (final (j, s) in data.series.indexed) {
      final points = [
        for (final (i, v) in s.values.indexed)
          c +
              at.ray(i) *
                  r *
                  (v! / at.scale / at.axis.max).clamp(0.0, 1.0) *
                  progress,
      ];
      final path = Path()..addPolygon(points, true);
      // 多组只画轮廓，避免叠色遮住网格和前一组的标记。
      if (data.series.length == 1) {
        canvas.drawPath(
          path,
          Paint()..color = colors[j].withValues(alpha: .14),
        );
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = colors[j]
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = 2,
      );
      for (final (i, p) in points.indexed) {
        _dot(canvas, p, colors[j], selected == i ? 4.5 : 2.6);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ChartPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.selected != selected ||
      oldDelegate.data != data ||
      oldDelegate.ink != ink ||
      oldDelegate.at != at ||
      !_sameValue(oldDelegate.colors, colors);
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.values,
    required this.total,
    required this.colors,
    required this.hole,
    required this.selected,
    required this.progress,
  });
  final List<double> values;
  final double total, hole, progress;
  final List<Color> colors;
  final int? selected;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero), r = size.shortestSide / 2 - 3;
    canvas.saveLayer(Offset.zero & size, Paint());
    final cut = Paint()
      ..blendMode = BlendMode.clear
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final edges = <double>[];
    var start = -math.pi / 2;
    for (final (i, v) in values.indexed) {
      final sweep = v / total * 2 * math.pi * progress;
      final box = Rect.fromCircle(
        center: c,
        radius: r + (selected == i ? 3 : 0),
      );
      final paint = Paint()
        ..color = colors[i].withValues(
          alpha: selected == null || selected == i ? 1 : .32,
        );
      if (values.length == 1 && progress == 1) {
        canvas.drawOval(box, paint);
      } else {
        canvas.drawArc(box, start, sweep, true, paint);
        edges.add(start);
      }
      start += sweep;
    }
    if (values.length > 1) {
      for (final a in edges) {
        canvas.drawLine(c, c + Offset.fromDirection(a, r + 4), cut);
      }
    }
    if (hole > 0) {
      canvas.drawCircle(c, r * hole, Paint()..blendMode = BlendMode.clear);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.selected != selected ||
      oldDelegate.hole != hole ||
      !_sameValue(oldDelegate.values, values) ||
      !_sameValue(oldDelegate.colors, colors);
}
