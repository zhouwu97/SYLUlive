part of 'figure_view.dart';

String _reading(double v) {
  if (v != 0 && (v.abs() < 0.01 || v.abs() >= 10000)) {
    return v.toStringAsExponential(2);
  }
  return _short(double.parse(v.toStringAsFixed(2)));
}

extension _PlaneDrawing on FigurePainter {
  // 先试标注的法线/角平分线，再试邻近方向。无解时显式报告，不把文字压在线上。
  void _place(
    String text,
    Offset anchor, {
    double direction = -math.pi / 2,
    double clearance = 7,
  }) {
    final size = _measure(text);
    for (final extra in [0, 8, 18, 30, 44]) {
      for (final step in [0, 1, -1, 2, -2, 3, -3, 4]) {
        final u = Offset.fromDirection(direction + math.pi * step / 4);
        final radius = (size.width * u.dx.abs() + size.height * u.dy.abs()) / 2;
        final box = this._box(text, anchor + u * (radius + clearance + extra));
        if (!_free(box)) continue;
        labels.add((text: text, bounds: box));
        return;
      }
    }
    throw const FormatException('标注过密，无法在 viewBox 内避开线条与文字');
  }

  void plane(Map<String, Object?> p) {
    final points = p['points'] as Map;
    final world = <String, Offset>{
      for (final e in points.entries)
        e.key: Offset(
          (e.value[0] as num).toDouble(),
          (e.value[1] as num).toDouble(),
        ),
    };
    List items(String key) => p[key] as List? ?? [];
    var bounds = Rect.fromPoints(world.values.first, world.values.first);
    for (final point in world.values) {
      bounds = bounds.expandToInclude(Rect.fromPoints(point, point));
    }
    for (final circle in items('circles')) {
      bounds = bounds.expandToInclude(
        Rect.fromCircle(
          center: world[circle[0]]!,
          radius: (circle[1] as num).toDouble(),
        ),
      );
    }
    // 相同的缩放系数保证角度和圆不变形，标注在原坐标中计量。
    viewBox = const Size(340, 256);
    final scale = bounds.longestSide == 0
        ? 1.0
        : math.min(258 / bounds.width, 178 / bounds.height);
    Offset project(Offset v) {
      final d = (v - bounds.center) * scale;
      return viewBox.center(Offset.zero) + Offset(d.dx, -d.dy);
    }

    final screen = world.map((k, v) => MapEntry(k, project(v)));
    final edges = <(Offset, Offset)>{};
    String? toneOf(List item, int count) =>
        item.length > count ? item[count] as String : null;
    void edge(Offset a, Offset b, [String? tone]) {
      if (a == b) throw const FormatException('线段两端不能重合');
      if (tone != null) {
        // 有颜色的边覆盖同一位置的普通边。
        strokes.removeWhere(
          (s) =>
              s.points.length == 2 &&
              ((s.points[0] == a && s.points[1] == b) ||
                  (s.points[0] == b && s.points[1] == a)),
        );
        edges.add((a, b));
        _path([a, b], _tone(tone), width: 2.4);
        return;
      }
      if (!edges.contains((b, a)) && edges.add((a, b))) _path([a, b], ink);
    }

    for (final polygon in items('polygons')) {
      for (var i = 0; i < polygon.length; i++) {
        edge(screen[polygon[i]]!, screen[polygon[(i + 1) % polygon.length]]!);
      }
    }
    for (final key in ['segments', 'lengths']) {
      for (final pair in items(key)) {
        edge(screen[pair[0]]!, screen[pair[1]]!, toneOf(pair, 2));
      }
    }
    for (final pair in items('vectors')) {
      final tone = toneOf(pair, 2);
      _arrow(
        screen[pair[0]]!,
        screen[pair[1]]!,
        tone == null ? _series(0) : _tone(tone),
        width: 2.4,
      );
    }
    for (final c in items('circles')) {
      _dot(screen[c[0]]!, scale * c[1], _series(2), fill: false);
    }
    final angles =
        <({Offset center, double radius, double direction, String text})>[];
    for (final a in items('angles')) {
      final b = screen[a[1]]!, u = screen[a[0]]! - b, v = screen[a[2]]! - b;
      edge(b, screen[a[0]]!);
      edge(b, screen[a[2]]!);
      final sweep = math.atan2(
        u.dx * v.dy - u.dy * v.dx,
        u.dx * v.dx + u.dy * v.dy,
      );
      final r = math.min(24.0, math.min(u.distance, v.distance) * .28);
      if (r < 4 || sweep == 0) throw const FormatException('角的两边太短或重合');
      _path(
        [
          for (var i = 0; i <= 24; i++)
            b + Offset.fromDirection(u.direction + sweep * i / 24, r),
        ],
        _series(1),
        width: 2,
      );
      angles.add((
        center: b,
        radius: r,
        direction: u.direction + sweep / 2,
        text: '${_reading(sweep.abs() * 180 / math.pi)}°',
      ));
    }
    final tones = p['tones'] as Map? ?? const {};
    for (final e in screen.entries) {
      final tone = tones[e.key] as String?;
      _dot(e.value, tone == null ? 3.5 : 4.5, _tone(tone ?? 'blue'));
    }
    for (final a in angles) {
      _place(a.text, a.center, direction: a.direction, clearance: a.radius + 4);
    }
    for (final pair in items('lengths')) {
      final a = screen[pair[0]]!, b = screen[pair[1]]!;
      final length = (world[pair[0]]! - world[pair[1]]!).distance;
      _place(
        _reading(length),
        (a + b) / 2,
        direction: (b - a).direction - math.pi / 2,
      );
      _tintLast(toneOf(pair, 2));
    }
    for (final e in screen.entries) {
      _place(
        e.key,
        e.value,
        direction: (e.value - viewBox.center(Offset.zero)).direction,
      );
      _tintLast(tones[e.key] as String?);
    }
  }
}
