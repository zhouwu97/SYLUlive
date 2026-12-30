part of 'figure_view.dart';

typedef _Tick = ({double value, String text});

// 从同一个步长得到位置和标签，不反复累加小数。跨度极小时保留足够的有效位。
List<_Tick> _ticks(double min, double max, int target) {
  final raw = (max - min) / target;
  final base = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
  final step = base * const [1, 2, 5, 10].firstWhere((v) => v * base >= raw);
  final start = (min / step - 1e-9).ceil(), end = (max / step + 1e-9).floor();
  String format(double v) {
    if (v == 0) return '0';
    if (v.abs() >= 1e5 || step < 0.001) {
      final digits = (math.log(v.abs() / step) / math.ln10).ceil().clamp(0, 13);
      return v.toStringAsExponential(digits);
    }
    return v.toStringAsFixed(
      (-math.log(step) / math.ln10 - 1e-9).ceil().clamp(0, 12),
    );
  }

  return [
    for (var i = start; i <= end; i++)
      (value: i * step, text: format(i * step)),
  ];
}

extension _PlotDrawing on FigurePainter {
  void plot(
    BuildContext context,
    Map<String, Object?> p,
  ) {
    final [double x0, double x1] = p['x'] as List;
    final [double y0, double y1] = p['y'] as List;
    final ys = _ticks(y0, y1, 5);
    double widest(List<_Tick> ticks) =>
        ticks.map((t) => _measure(t.text).width).reduce(math.max);
    var xs = _ticks(x0, x1, 5);
    double needed(List<_Tick> ticks) =>
        (widest(ticks) + 6) * (x1 - x0) / (ticks[1].value - ticks[0].value);
    for (var count = 4; count >= 2; count--) {
      if (needed(xs) <= 260) {
        break;
      }
      final fewer = _ticks(x0, x1, count);
      if (fewer.length >= 2) xs = fewer;
    }
    final left = math.max(widest(ys) + 14, widest(xs) / 2 + 5);
    final right = math.max(_measure('x').width + 8, widest(xs) / 2 + 5);
    final width = math.max(needed(xs), math.max(260.0, 340 - left - right));
    final rowHeight = [
      ...xs,
      ...ys,
    ].map((v) => _measure(v.text).height).reduce(math.max);
    final area = Rect.fromLTWH(
      left,
      _measure('y').height + rowHeight / 2 + 5,
      width,
      188,
    );
    plotArea = area;
    viewBox = Size(area.right + right, area.bottom + 1.5 * rowHeight + 6);
    double x(num v) => area.left + (v - x0) / (x1 - x0) * width;
    double y(num v) => area.bottom - (v - y0) / (y1 - y0) * area.height;
    Offset point(List pair) => Offset(x(pair.first), y(pair[1]));
    final axis = ink.withValues(alpha: .67);
    _label('x', Offset(area.right + right / 2, area.center.dy));
    _label('y', Offset(area.left, _measure('y').height / 2 + 1));
    if (p['span'] case final List span) {
      _interval(span, x(span[0]), x(span[1]));
    }
    final marks = p['marks'] as List? ?? [];
    bool labeled(List m) =>
        m.length >= 3 && m[2] != null && '${m[2]}'.trim().isNotEmpty;
    String? toneOf(List m) => m.length > 3 ? m[3] as String : null;
    final hasLabels = marks.any((m) => labeled(m));
    final grid = <(Offset, Offset)>[];
    void rule(Offset a, Offset b, bool zero) {
      if (!zero && hasLabels) {
        grid.add((a, b));
        return;
      }
      _path(
        [a, b],
        zero ? axis : ink.withValues(alpha: .13),
        width: zero ? 1.3 : 0.8,
        clipped: true,
      );
    }

    for (final tick in xs) {
      final u = x(tick.value);
      rule(Offset(u, area.top), Offset(u, area.bottom), tick.value == 0);
      _label(tick.text, Offset(u, area.bottom + rowHeight + 3));
    }
    for (final tick in ys) {
      final v = y(tick.value);
      rule(Offset(area.left, v), Offset(area.right, v), tick.value == 0);
      _label(
        tick.text,
        Offset(area.left - 7 - _measure(tick.text).width / 2, v),
      );
    }
    if (x0 > 0 || x1 < 0) rule(area.topLeft, area.bottomLeft, true);
    if (y0 > 0 || y1 < 0) rule(area.bottomLeft, area.bottomRight, true);
    final guides = p['guides'] as Map? ?? {};
    for (final key in ['x', 'y']) {
      for (final item in guides[key] as List? ?? []) {
        // 没有指定含义的参考线用中性灰，不占用数据色。
        final value = item is List ? item.first as num : item as num;
        final color = item is List
            ? _tone(item.last as String)
            : ink.withValues(alpha: .5);
        final start = key == 'x'
            ? Offset(x(value), area.top)
            : Offset(area.left, y(value));
        final unit = key == 'x' ? const Offset(0, 1) : const Offset(1, 0);
        final span = key == 'x' ? area.height : area.width;
        for (var i = 0.0; i < span; i += 8) {
          _path(
            [start + unit * i, start + unit * math.min(span, i + 4)],
            color,
            width: 1.4,
            clipped: true,
          );
        }
      }
    }
    final baseline = y(0).clamp(area.top, area.bottom);
    final lines =
        <({List<Offset> points, Color color, FigureLineStyle style})>[];
    var showLegend = false;
    for (final (i, curve) in (p['curves'] as List).indexed) {
      final explicit = _color(context, curve['color'], foreground: true);
      final color = explicit == null || explicit.a == 0 ? _series(i) : explicit;
      if (curve['scatter'] case final List data when data.isNotEmpty) {
        final centers = [for (final pair in data) point(pair)];
        scatter.add((
          centers: centers,
          data: data,
          color: color,
          label: curve['label']?.toString() ?? '第 ${i + 1} 组',
        ));
        // 标注避让只检查覆盖的网格，避免每个候选位置扫描整组散点。
        if (hasLabels) {
          for (final p in centers) {
            _occupied.add(((p.dx / 12).floor(), (p.dy / 12).floor()));
          }
        }
      }
      final style = FigureLineStyle(curve, FigureLineStyle.plotWidth);
      if (curve['scatter'] == null && (curve['paths'] as List).isNotEmpty) {
        if (curve['label'] != null || style.explicit) showLegend = true;
        legend.add((
          label: curve['label'] as String? ?? '第 ${i + 1} 条',
          color: color,
          style: style,
        ));
      }
      for (final path in curve['paths'] as List) {
        final coords = [for (final pair in path as List) point(pair)];
        if (curve['fill'] == true) {
          _path(
            [
              Offset(coords.first.dx, baseline),
              ...coords,
              Offset(coords.last.dx, baseline),
            ],
            color.withValues(alpha: .14),
            fill: true,
            clipped: true,
          );
        }
        lines.add((points: coords, color: color, style: style));
      }
    }
    if (!showLegend) legend.clear();
    for (final line in lines) {
      _path(
        line.points,
        line.color,
        width: line.style.width,
        dashed: line.style.dashed,
        clipped: true,
      );
    }
    for (final m in marks) {
      final tone = toneOf(m);
      _dot(
        point(m),
        tone == null ? 4 : 4.5,
        tone == null ? _series(1) : _tone(tone),
      );
    }
    if (!hasLabels) return;
    final firstMark = labels.length;
    for (final m in marks) {
      if (labeled(m)) {
        final before = labels.length, lines = strokes.length;
        _mark(m[2], point(m));
        final tone = toneOf(m);
        if (labels.length > before) _tintLast(tone);
        // 引线跟随所标点的颜色。
        if (tone != null && strokes.length > lines) {
          final s = strokes.removeLast();
          strokes.add((
            points: s.points,
            color: _tone(tone),
            width: s.width,
            fill: s.fill,
            clipped: s.clipped,
            dashed: s.dashed,
          ));
        }
      }
    }
    _gridBehindLabels(grid, firstMark);
  }

  // 刻度下方单独留一行，不挤占曲线或遮住标记。极短的区间用端线。
  void _interval(List span, double start, double end) {
    final tone = span.length == 4 ? span[3] as String : 'orange';
    final color = _tone(tone);
    final y = viewBox.height + 7;
    _path([Offset(start, y), Offset(end, y)], color);
    final head = math.min(5.0, (end - start) / 3);
    for (final (at, offset) in [(start, head), (end, -head)]) {
      final wing = head < 2 ? at : at + offset;
      _path(
          [Offset(wing, y - 3.5), Offset(at, y), Offset(wing, y + 3.5)], color);
    }
    viewBox = Size(viewBox.width, y + 7);
    if (span.length < 3) return;
    var text = _short(span[2]);
    final available = viewBox.width - 8;
    for (final count in [16, 10, 6, 3, 1]) {
      if (_measure(text).width <= available) break;
      text = '${text.characters.take(count)}…';
    }
    final size = _measure(text);
    if (size.width > available) return;
    final pad = 4 + size.width / 2;
    final x = ((start + end) / 2).clamp(pad, viewBox.width - pad);
    _label(text, Offset(x, viewBox.height + size.height / 2));
    _tintLast(tone);
    viewBox = Size(viewBox.width, viewBox.height + size.height + 3);
  }

  // 标签贴着点时先试四个象限，再试正上、正下及两侧。贴边的居中候选沿边向内移。
  bool _nearMark(String text, Offset anchor) {
    final area = plotArea!.deflate(3);
    final size = _measure(text);
    if (size.width > area.width || size.height > area.height) return false;
    final w = size.width / 2, h = size.height / 2;
    final midX = anchor.dx.clamp(area.left + w, area.right - w);
    final midY = anchor.dy.clamp(area.top + h, area.bottom - h);
    bool fits(Rect box) =>
        box.left >= area.left &&
        box.right <= area.right &&
        box.top >= area.top &&
        box.bottom <= area.bottom &&
        _free(box);
    for (final gap in [8.0, 15.0, 23.0]) {
      final right = anchor.dx + w + gap, left = anchor.dx - w - gap;
      final up = anchor.dy - h - gap, down = anchor.dy + h + gap;
      for (final center in [
        Offset(right, up),
        Offset(left, up),
        Offset(right, down),
        Offset(left, down),
        Offset(midX, up),
        Offset(midX, down),
        Offset(right, midY),
        Offset(left, midY),
      ]) {
        final box = this._box(text, center);
        if (!fits(box)) continue;
        labels.add((text: text, bounds: box));
        return true;
      }
    }
    // 底部的点如果被曲线和参考线夹住，先在附近用短引线，再考虑顶部空行。
    if (anchor.dy - area.top < 64 || size.width > area.width * .4) return false;
    // 坐标轴和斜线同时经过锚点时，正上方和对角线往往都被占用。
    // 沿两轴交错探测短引线，避免标注跨过整幅图。
    final insetLeft = (anchor.dx - w - 8).clamp(area.left + w, area.right - w);
    final insetRight = (anchor.dx + w + 8).clamp(area.left + w, area.right - w);
    for (var gap = 32.0; gap < area.height / 2; gap += 8) {
      final right = anchor.dx + w + gap, left = anchor.dx - w - gap;
      final up = anchor.dy - h - gap, down = anchor.dy + h + gap;
      for (final center in [
        Offset(right, midY),
        Offset(left, midY),
        Offset(midX, up),
        Offset(midX, down),
        for (final x in [right, left]) ...[
          Offset(x, anchor.dy - h - 8),
          Offset(x, anchor.dy + h + 8),
        ],
        for (final y in [up, down]) ...[
          Offset(insetRight, y),
          Offset(insetLeft, y),
        ],
      ]) {
        final box = this._box(text, center);
        if (!fits(box)) continue;
        // 沿点到字框中心的射线停在框外，避免沿着边缘坐标轴描线。
        final delta = center - anchor;
        final scale =
            math.max(delta.dx.abs() / (w + 3), delta.dy.abs() / (h + 3));
        if (scale <= 1) continue;
        final tip = center - delta / scale;
        if (!_clearLeader(anchor, tip)) continue;
        _path([anchor, tip], _series(1), width: 1.1);
        labels.add((text: text, bounds: box));
        return true;
      }
    }
    return false;
  }

  bool _clearLeader(Offset anchor, Offset tip) =>
      !labels.any((l) => _crosses(l.bounds.inflate(2), anchor, tip)) &&
      !circles.any((c) =>
          c.center != anchor &&
          _crosses(Rect.fromCircle(center: c.center, radius: c.radius + 1),
              anchor, tip));

  // 利用绘图区上方的留白，不改变数据比例和控件占位。引线不得穿过已有标签或其他点。
  bool _callout(String text, Offset anchor) {
    final area = plotArea!;
    final size = _measure(text);
    final lo = area.left + _measure('y').width / 2 + 4 + size.width / 2;
    final hi = viewBox.width - 3 - size.width / 2;
    if (lo > hi || size.height + 11 > area.top) return false;
    // 同侧的相邻标注可共用上方空行，先尝试已有标签旁边的空位。
    final pad = size.width / 2 + 5;
    final slots = <double>{anchor.dx.clamp(lo, hi), lo, hi};
    for (final label in labels) {
      if (label.bounds.top > size.height + 8) continue;
      slots.add(label.bounds.right + pad);
      slots.add(label.bounds.left - pad);
    }
    final nearby = slots.where((x) => x >= lo && x <= hi).toList()
      ..sort((a, b) => (a - anchor.dx).abs().compareTo((b - anchor.dx).abs()));
    for (final x in nearby) {
      final box = this._box(text, Offset(x, 3 + size.height / 2));
      if (!_free(box)) continue;
      for (final shift in [18.0, -18.0, 0.0]) {
        final tip = Offset(
          (anchor.dx + shift).clamp(box.left, box.right),
          box.bottom + 3,
        );
        if (!_clearLeader(anchor, tip)) continue;
        _path([anchor, tip], _series(1), width: 1.1);
        labels.add((text: text, bounds: box));
        return true;
      }
    }
    return false;
  }

  void _mark(Object? value, Offset anchor) {
    bool place(String text) {
      if (text.length > 256 || _measure(text).isEmpty) return false;
      if (_nearMark(text, anchor)) return true;
      if (!_callout(text, anchor)) return false;
      return true;
    }

    final text = value is String
        ? value.replaceAll(RegExp(r'[\r\n\u2028\u2029]+'), ' ').trim()
        : value is num && value.isFinite
            ? _short(value)
            : '';
    if (text.isNotEmpty && place(text)) return;
    // 按字素截断，不拆开组合字符。限制候选数及送入排字器的文本长度。
    final prefix = text.characters.take(17);
    for (final length in [16, 10, 6, 3, 1]) {
      if (prefix.length > length && place('${prefix.take(length)}…')) {
        return;
      }
    }
  }

  // 弱网格只作背景，按最终字框断开。轴线、参考线、曲线始终参与避让。
  void _gridBehindLabels(List<(Offset, Offset)> grid, int firstMark) {
    final lines = <_Stroke>[];
    final color = ink.withValues(alpha: .13);
    final boxes = [for (final l in labels.skip(firstMark)) l.bounds.inflate(3)];
    for (final (a, b) in grid) {
      final vertical = a.dx == b.dx;
      final end = vertical ? b.dy : b.dx;
      var start = vertical ? a.dy : a.dx;
      Offset at(double v) => vertical ? Offset(a.dx, v) : Offset(v, a.dy);
      void drawTo(double v) {
        if (start >= v) return;
        lines.add((
          points: [at(start), at(v)],
          color: color,
          width: .8,
          dashed: false,
          fill: false,
          clipped: true,
        ));
      }

      final gaps = <(double, double)>[];
      for (final box in boxes) {
        if (_crosses(box, a, b)) {
          gaps.add(vertical ? (box.top, box.bottom) : (box.left, box.right));
        }
      }
      gaps.sort((a, b) => a.$1.compareTo(b.$1));
      for (final gap in gaps) {
        drawTo(gap.$1);
        start = math.max(start, gap.$2);
      }
      drawTo(end);
    }
    strokes.insertAll(0, lines);
  }
}
