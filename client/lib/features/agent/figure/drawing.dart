part of 'figure_view.dart';

Widget _figure(FigureNode node) => LayoutBuilder(
      builder: (context, constraints) {
        final theme = Theme.of(context);
        final d = FigurePainter._(
          AppThemeTokens.of(context).textPrimary,
          theme.brightness == Brightness.dark,
          theme.textTheme.bodyMedium ?? DefaultTextStyle.of(context).style,
        );
        try {
          switch (node.type) {
            case 'plot':
              d.plot(context, node.props);
            case 'plane':
              d.plane(node.props);
            case 'tiles':
              d.tiles(node.props);
            case 'network':
              d.network(node.props);
          }
          d._verify();
          final note = node.scatterNotice;
          final width = math.min(
            constraints.maxWidth,
            math.min(520.0, d.viewBox.width),
          );
          final height = width * d.viewBox.height / d.viewBox.width;
          if (width <= 0 || height > constraints.maxHeight + 0.01) {
            throw const FormatException('图形容器尺寸不足，布局溢出');
          }
          final plot = d.scatter.isEmpty && note == null
              ? CustomPaint(size: Size(width, height), painter: d)
              : _ScatterView(
                  painter: d,
                  note: note,
                  size: Size(width, height),
                  key: ObjectKey(node),
                );
          return Align(
            heightFactor: 1,
            child: Semantics(
              image: true,
              label: [
                ...d.labels.map((l) => l.text),
                for (final line in d.legend) line.style.describe(line.label),
              ].join('，'),
              child: d.legend.isEmpty
                  ? plot
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [plot, FigureLineLegend(d.legend)],
                    ),
            ),
          );
        } on FormatException {
          return const Text(figureError);
        }
      },
    );

typedef _Stroke = ({
  List<Offset> points,
  Color color,
  double width,
  bool fill,
  bool clipped,
  bool dashed,
});
typedef _Dot = ({Offset center, double radius, Color color, bool fill});
typedef _Panel = ({Rect rect, String? tone, bool muted, bool pointer});

/// 文字和连线共用同一组布局度量。
class FigurePainter extends CustomPainter {
  FigurePainter._(this.ink, this.dark, this.labelStyle);
  final Color ink;
  final bool dark;
  final TextStyle labelStyle;
  final labels = <({String text, Rect bounds})>[];
  final strokes = <_Stroke>[];
  final circles = <_Dot>[];
  final legend = <FigureLineKey>[];
  final scatter = <_ScatterGroup>[];
  final _occupied = <(int, int)>{};
  final panels = <_Panel>[];
  // 按 labels 下标记录文字颜色，未记录的用正文色。颜色不改变字形度量。
  final labelTones = <int, String>{};
  late Size viewBox;
  Rect? plotArea;
  final _sizes = <String, Size>{};

  // 前四色按蓝、橙、绿、紫排列，多曲线再补两色。
  Color _series(int i) => switch (i % 6) {
        0 => _tone('blue'),
        1 => _tone('orange'),
        2 => _tone('green'),
        3 => _tone('purple'),
        4 => dark ? const Color(0xffff93b4) : const Color(0xffb32b65),
        _ => dark ? const Color(0xffccda75) : const Color(0xff677606),
      };
  Color _tone(String token) => figureSeriesColor(token, dark: dark);
  Color _toneText(String token) => figureTextColor(token, dark: dark);
  void _tintLast(String? tone) {
    if (tone != null && labels.isNotEmpty) labelTones[labels.length - 1] = tone;
  }

  TextPainter _text(String text, [Color? color]) => TextPainter(
        text: TextSpan(
          text: text,
          style: labelStyle.copyWith(
            color: color ?? ink,
            fontSize: 14,
            height: 1.2,
            fontWeight: FontWeight.w500,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
  Size _measure(String text) => _sizes.putIfAbsent(text, () {
        final t = _text(text);
        final size = t.size;
        t.dispose();
        return size;
      });
  Rect _box(String text, Offset center) =>
      center - _measure(text).center(Offset.zero) & _measure(text);
  void _label(String text, Offset center) =>
      labels.add((text: text, bounds: _box(text, center)));

  void _path(
    List<Offset> points,
    Color color, {
    double width = 1.6,
    bool fill = false,
    bool clipped = false,
    bool dashed = false,
  }) {
    strokes.add((
      points: points,
      color: color,
      width: width,
      fill: fill,
      clipped: clipped,
      dashed: dashed,
    ));
  }

  void _dot(Offset center, double radius, Color color, {bool fill = true}) {
    circles.add((center: center, radius: radius, color: color, fill: fill));
  }

  void _arrow(Offset a, Offset b, Color color, {double width = 2}) {
    final len = (b - a).distance;
    if (len < 3) throw const FormatException('向量或箭头太短，无法分辨方向');
    final delta = (b - a) / len * math.min(9.0, len * 0.45);
    final side = Offset(-delta.dy, delta.dx) * 0.45;
    _path([a, b - delta * 0.5], color, width: width);
    _path([b, b - delta + side, b - delta - side, b], color, fill: true);
  }

  // 矩形与线段在 x、y 和线段法线三个投影上都相交才会碰撞。
  bool _crosses(Rect r, Offset a, Offset b) {
    if (math.max(a.dx, b.dx) < r.left ||
        math.min(a.dx, b.dx) > r.right ||
        math.max(a.dy, b.dy) < r.top ||
        math.min(a.dy, b.dy) > r.bottom) {
      return false;
    }
    final n = Offset(a.dy - b.dy, b.dx - a.dx);
    final d = r.center - a;
    return (n.dx * d.dx + n.dy * d.dy).abs() * 2 <=
        n.dx.abs() * r.width + n.dy.abs() * r.height;
  }

  bool _free(Rect box) {
    final r = box.inflate(2);
    if (!_inside(r) || labels.any((l) => l.bounds.inflate(1).overlaps(r))) {
      return false;
    }
    if (_occupied.isNotEmpty) {
      final bounds = r.inflate(4);
      for (var i = (bounds.left / 12).floor();
          i <= (bounds.right / 12).floor();
          i++) {
        for (var j = (bounds.top / 12).floor();
            j <= (bounds.bottom / 12).floor();
            j++) {
          if (_occupied.contains((i, j))) return false;
        }
      }
    }
    for (final c in circles) {
      final dx = (r.center.dx - c.center.dx).abs(),
          dy = (r.center.dy - c.center.dy).abs();
      final near = Offset(
        math.max(0, dx - r.width / 2),
        math.max(0, dy - r.height / 2),
      ).distance;
      final far = Offset(dx + r.width / 2, dy + r.height / 2).distance;
      if (near <= c.radius + 1 && (c.fill || far >= c.radius - 1)) return false;
    }
    for (final s in strokes) {
      if (s.fill && s.clipped) continue;
      final area = r.inflate(s.width / 2);
      for (var i = 1; i < s.points.length; i++) {
        if (_crosses(area, s.points[i - 1], s.points[i])) return false;
      }
    }
    return true;
  }

  bool _inside(Rect box) =>
      box.isFinite &&
      box.left >= -0.001 &&
      box.top >= -0.001 &&
      box.right <= viewBox.width + 0.001 &&
      box.bottom <= viewBox.height + 0.001;
  void _verify() {
    const error = FormatException('图元超出 viewBox');
    if (viewBox.isEmpty || !viewBox.isFinite || viewBox.longestSide > 5000) {
      throw error;
    }
    for (final (i, l) in labels.indexed) {
      if (!_inside(l.bounds)) throw error;
      if (labels.take(i).any((other) => other.bounds.overlaps(l.bounds))) {
        throw const FormatException('图中文字重叠');
      }
    }
    for (final (i, p) in panels.indexed) {
      if (!_inside(p.rect.inflate(1))) throw error;
      if (panels.take(i).any((other) => other.rect.overlaps(p.rect))) {
        throw const FormatException('节点重叠');
      }
    }
    for (final group in scatter) {
      if (!group.centers.every(plotArea!.inflate(.001).contains)) throw error;
    }
    for (final c in circles) {
      if (!_inside(Rect.fromCircle(center: c.center, radius: c.radius + 1))) {
        throw error;
      }
    }
    for (final s in strokes) {
      for (final p in s.points) {
        if (!p.isFinite ||
            (s.clipped
                ? !plotArea!.inflate(0.001).contains(p)
                : !_inside(Rect.fromCircle(center: p, radius: s.width / 2)))) {
          throw error;
        }
      }
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / viewBox.width, size.height / viewBox.height);
    final pen = Paint()
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    for (final s in strokes) {
      if (s.clipped) {
        canvas.save();
        canvas.clipRect(plotArea!);
      }
      final path = Path()..addPolygon(s.points, s.fill);
      canvas.drawPath(
        s.dashed ? figureDashedPath(path) : path,
        pen
          ..color = s.color
          ..style = s.fill ? PaintingStyle.fill : PaintingStyle.stroke
          ..strokeWidth = s.width,
      );
      if (s.clipped) canvas.restore();
    }
    for (final group in scatter) {
      canvas.drawPoints(
        PointMode.points,
        group.centers,
        pen
          ..color = group.color.withValues(alpha: .82)
          ..style = PaintingStyle.stroke
          ..strokeWidth = group.centers.length > 400 ? 4 : 7,
      );
    }
    for (final c in circles) {
      canvas.drawCircle(
        c.center,
        c.radius,
        pen
          ..color = c.color
          ..strokeWidth = 1.6
          ..style = c.fill ? PaintingStyle.fill : PaintingStyle.stroke,
      );
    }
    for (final p in panels) {
      final box = RRect.fromRectAndRadius(p.rect, const Radius.circular(7));
      final tone = p.tone == null ? null : _tone(p.tone!);
      canvas.drawRRect(
        box,
        pen
          ..style = PaintingStyle.fill
          ..color = tone != null
              ? tone.withValues(alpha: dark ? .22 : .13)
              : ink.withValues(alpha: p.muted ? .015 : .04),
      );
      canvas.drawRRect(
        box,
        pen
          ..style = PaintingStyle.stroke
          ..strokeWidth = tone != null ? 1.8 : 1
          ..color = tone ?? ink.withValues(alpha: p.muted ? .12 : .27),
      );
      if (p.pointer) {
        final tip = p.rect.topCenter + const Offset(0, 9);
        canvas.drawPath(
          Path()
            ..addPolygon([
              tip,
              tip - const Offset(5, 7),
              tip + const Offset(5, -7),
            ], true),
          pen
            ..style = PaintingStyle.fill
            ..color = _series(1),
        );
      }
    }
    for (final (i, l) in labels.indexed) {
      final tone = labelTones[i];
      final t = _text(
        l.text,
        tone == null
            ? null
            : tone == 'muted'
                ? ink.withValues(alpha: .63)
                : _toneText(tone),
      );
      t.paint(canvas, l.bounds.topLeft);
      t.dispose();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(FigurePainter oldDelegate) => oldDelegate != this;
}

String _short(Object? v) {
  final s = '$v';
  return v is num && s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
}
