part of 'language.dart';

typedef _XY = (double, double);

/// 在解释器内消费箭头函数，返回的快照只含裁剪好的折线数据。
/// 与普通表达式共享状态跟踪、调用深度与步数上限。
extension _Curves on _Runtime {
  void _plot(Map<String, Object?> p, Object? raw, int at) {
    _XY range(String key) {
      final pair = _list(p[key] ?? [-5, 5], at, 2, 2);
      final a = _coordinate(pair.first, at), b = _coordinate(pair.last, at);
      if (b - a < math.max(1e-12, math.max(a.abs(), b.abs()) * 1e-10)) {
        fail(at, '$key 范围须递增且有足够数值精度');
      }
      p[key] = List.unmodifiable([a, b]);
      return (a, b);
    }

    final x = range('x'), y = range('y');
    // 只保留当前窗口内的装饰。先验证两个坐标，再裁剪，避免把非有限点当作越界点。
    bool inside(Object? value, _XY axis) {
      if (value is! num || !value.isFinite) fail(at, '标注和参考线坐标必须是有限数');
      return value >= axis.$1 && value <= axis.$2;
    }

    final marks = <List>[];
    for (final m in _list(p['marks'] ?? [], at, 16)) {
      final point = _list(m, at, 4, 2);
      if (point.length == 4) _tone(point[3], at);
      final inX = inside(point[0], x), inY = inside(point[1], y);
      if (inX && inY) marks.add(point);
    }
    if (p.containsKey('marks')) p['marks'] = List.unmodifiable(marks);
    // 长度必须对应两个真实端点。把越界端点移到边缘会标出错误的距离。
    if (p.containsKey('span')) {
      final span = _list(p['span'], at, 4, 2);
      final a = _coordinate(span[0], at), b = _coordinate(span[1], at);
      if (span.length >= 3) _label(span[2], at);
      if (span.length == 4) _tone(span[3], at);
      if (inside(a, x) && inside(b, x) && a != b) {
        p['span'] = List.unmodifiable(
            [math.min(a, b), math.max(a, b), ...span.skip(2)]);
      } else {
        p.remove('span');
      }
    }
    final guides = p['guides'] ?? {};
    if (guides is! Map || guides.keys.any((k) => k != 'x' && k != 'y')) {
      fail(at, 'guides 需要 x 或 y 坐标数组');
    }
    if (p.containsKey('guides')) {
      p['guides'] = Map.unmodifiable({
        for (final key in guides.keys)
          key: List.unmodifiable(
            _list(guides[key] ?? [], at, 12).where((v) {
              // 参考线可写数值或 [数值,"颜色"]。
              if (v is List) {
                _list(v, at, 2, 2);
                _tone(v.last, at);
                return inside(v.first, key == 'x' ? x : y);
              }
              return inside(v, key == 'x' ? x : y);
            }),
          ),
      });
    }
    final curves = <Object?>[];
    var visible = false;
    for (final item in _list(raw, at, 6, 1)) {
      final spec = item is Map ? item : {'fn': item};
      if (spec.containsKey('scatter')) {
        final series = _scatter(spec, x, y, at);
        if ((series['scatter'] as List).isNotEmpty) visible = true;
        curves.add(series);
        continue;
      }
      if (spec.keys.any(
            (k) => !const {
              'fn',
              'points',
              'fill',
              'color',
              'label',
              'width',
              'dashed',
            }.contains(k),
          ) ||
          spec.containsKey('points') == spec.containsKey('fn') ||
          spec.containsKey('fill') && spec['fill'] is! bool ||
          spec.containsKey('color') && spec['color'] is! String) {
        fail(at, '每条曲线需要 fn 或 points，可选 color、label、布尔 fill、width 和 dashed');
      }
      if (spec.containsKey('label')) _label(spec['label'], at);
      if (FigureLineStyle.error(spec) case final reason?) fail(at, reason);
      final path = _ClippedPath(x, y);
      if (spec.containsKey('points')) {
        _XY? last;
        for (final point in _list(spec['points'], at, 1024, 2)) {
          tick(at, 4);
          if (point == null) {
            last = null;
            path.gap();
            continue;
          }
          final pair = _list(point, at, 2, 2);
          if (pair.any((v) => v is! num)) fail(at, '轨迹点需要两个数');
          if (pair.any((v) => !(v as num).isFinite)) {
            last = null;
            path.gap();
            continue;
          }
          final next = (_coordinate(pair[0], at), _coordinate(pair[1], at));
          if (last != null) path.line(last, next);
          last = next;
        }
      } else {
        final fn = spec['fn'];
        if (fn is! _Closure || fn.arrow.parameters.length != 1) {
          fail(at, '函数须为单参数箭头表达式');
        }
        // 只有函数采样内部允许除零成为断点，控件及其他属性仍需有限值。
        _samplingCurve = true;
        try {
          path.sample((v) {
            final result = call(fn, [v], at);
            if (result == null) return double.nan;
            if (result is! num) fail(at, '函数结果须为数或 null');
            return result.toDouble();
          });
        } finally {
          _samplingCurve = false;
        }
      }
      // 空序列也保留原位，随滑块出入视区时其他曲线的色序不变。
      if (path.paths.isNotEmpty) visible = true;
      curves.add({
        'paths': path.paths,
        if (spec['fill'] == true) 'fill': true,
        for (final key in ['color', 'label', 'width', 'dashed'])
          if (spec.containsKey(key)) key: spec[key],
      });
    }
    if (!visible) fail(at, '曲线在绘图区内无可见线段');
    p['curves'] = data(curves, at);
  }

  Map<String, Object?> _scatter(Map spec, _XY x, _XY y, int at) {
    if (spec.keys.any(
          (k) => !const {'scatter', 'label', 'color', 'trend'}.contains(k),
        ) ||
        spec.containsKey('trend') && spec['trend'] is! bool) {
      fail(at, '散点组仅支持 scatter、label、color 和布尔 trend');
    }
    if (spec.containsKey('label')) _label(spec['label'], at);
    if (spec.containsKey('color')) _tone(spec['color'], at);
    final points = _list(spec['scatter'], at, 4096, 1);
    final visible = <List<double>>[];
    final fit = spec['trend'] == true ? _Regression() : null;
    for (final pair in points) {
      tick(at, 4);
      _list(pair, at, 2, 2);
      final u = _coordinate(pair[0], at), v = _coordinate(pair[1], at);
      fit?.add(u, v);
      if (u >= x.$1 && u <= x.$2 && v >= y.$1 && v <= y.$2) visible.add([u, v]);
    }
    final path = _ClippedPath(x, y);
    if (visible.isNotEmpty) fit?.draw(path);
    return {
      'scatter': visible,
      'outside': points.length - visible.length,
      'paths': path.paths,
      if (spec['color'] != null) 'color': spec['color'],
      if (spec['label'] != null) 'label': spec['label'],
    };
  }
}

// 在线中心化最小二乘，先纳入全组，再对观测区间内的拟合线裁剪。
// 以第一个点为原点，减小大坐标、小跨度数据的舍入误差。
class _Regression {
  int count = 0;
  double x0 = 0, y0 = 0, meanX = 0, meanY = 0, xx = 0, xy = 0;
  double low = 0, high = 0;

  void add(double x, double y) {
    if (count++ == 0) {
      x0 = x;
      y0 = y;
      return;
    }
    x -= x0;
    y -= y0;
    low = math.min(low, x);
    high = math.max(high, x);
    final dx = x - meanX;
    meanX += dx / count;
    meanY += (y - meanY) / count;
    xx += dx * (x - meanX);
    xy += dx * (y - meanY);
  }

  void draw(_ClippedPath path) {
    if (xx <= 0) return;
    final slope = xy / xx;
    if (!slope.isFinite) return;
    _XY end(double x) => (x0 + x, y0 + meanY + slope * (x - meanX));
    path.line(end(low), end(high));
  }
}

class _ClippedPath {
  _ClippedPath(this.x, this.y);
  final _XY x, y;
  final paths = <List<List<double>>>[];
  List<List<double>>? _current;
  void gap() => _current = null;

  // Liang–Barsky，保留两端都在外部但穿过视区的部分。离开后重新入界另起一笔。
  void line(_XY a, _XY b) {
    final dx = b.$1 - a.$1, dy = b.$2 - a.$2;
    var start = 0.0, end = 1.0;
    bool cut(double p, double q) {
      if (p == 0) return q >= 0;
      if (p < 0) {
        start = math.max(start, q / p);
      } else {
        end = math.min(end, q / p);
      }
      return start < end;
    }

    if (!cut(-dx, a.$1 - x.$1) ||
        !cut(dx, x.$2 - a.$1) ||
        !cut(-dy, a.$2 - y.$1) ||
        !cut(dy, y.$2 - a.$2)) {
      gap();
      return;
    }
    if (a == b) return;
    List<double> at(double t) => [
          (a.$1 + dx * t).clamp(x.$1, x.$2),
          (a.$2 + dy * t).clamp(y.$1, y.$2),
        ];
    if (_current == null || start > 0) {
      _current = [at(start)];
      paths.add(_current!);
    }
    _current!.add(at(end));
    if (end < 1) gap();
  }

  void sample(double Function(double) f) {
    final height = y.$2 - y.$1;
    void interval(_XY a, _XY b, int depth, [double parentError = 0]) {
      final mid = (a.$1 + b.$1) / 2;
      final v = f(mid);
      final left = a.$2, right = b.$2;
      if (!left.isFinite || !right.isFinite || !v.isFinite) {
        gap();
        return;
      }
      final lo = math.min(left, right), hi = math.max(left, right);
      if (lo > y.$2 && v > y.$2 || hi < y.$1 && v < y.$1) {
        gap();
        return;
      }
      // 不能只看相邻点的竖直跨度，陡直连续线也可能穿越整个视区。
      // 对弦中点偏差大的区间细分。极点两侧即使均在视区内也会反向折返。
      final error = (v - (left / 2 + right / 2)).abs();
      final reversal = (v < lo || v > hi) && lo < 0 && hi > 0;
      // 陡坡的拐点也可能恰好落在弦上，区间较宽时仍需继续探测。
      final narrow = depth <= 2;
      final split = reversal || !narrow && (left - right).abs() > height / 8;
      if (!split && error <= height / 800) {
        line(a, b);
        return;
      }
      if (depth == 0) {
        gap();
        return;
      }
      // 平滑弧段对半细分后弦高误差通常降至约 1/4，跳变则不收敛。
      // 复用已算出的中点画两段。窄于一个逻辑像素时放宽弦高，保留原递归上限。
      final point = (mid, v);
      if (!split &&
          error < parentError / 2 &&
          error <= height / (narrow ? 80 : 200)) {
        line(a, point);
        line(point, b);
        return;
      }
      interval(a, point, depth - 1, error);
      interval(point, b, depth - 1, error);
    }

    const count = 128;
    var previous = (x.$1, f(x.$1));
    for (var i = 1; i <= count; i++) {
      // 保留首尾和偶数位置的锚点，错开相邻区间，避免整周期波形总在同一相位采样。
      final index = i.isOdd ? i + 0.125 : i;
      final u = i == count ? x.$2 : x.$1 + (x.$2 - x.$1) * index / count;
      final next = (u, f(u));
      interval(previous, next, 5);
      previous = next;
    }
  }
}
