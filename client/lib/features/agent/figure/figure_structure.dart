part of 'figure_view.dart';

extension _StructureDrawing on FigurePainter {
  /// 单元格的数据色。优先级：结果 > 焦点 > 来源 > 指定色 > 高亮 > 指针，
  /// 都没有时普通格用正文色，pending 中的格淡出。
  String? _role(Map<String, Object?> p, int i) {
    if (p['result'] == i) return 'green';
    if (p['focus'] == i) return 'orange';
    final from = p['from'] as List? ?? const [];
    if (from.isNotEmpty && from.first == i) return 'blue';
    if (from.length > 1 && from[1] == i) return 'purple';
    final tones = p['tones'] as Map? ?? const {};
    for (final e in tones.entries) {
      if (num.tryParse('${e.key}') == i) return e.value as String;
    }
    if ((p['highlight'] as List? ?? const []).contains(i)) return 'blue';
    if (p['pointer'] == i) return 'orange';
    return null;
  }

  bool _muted(Map<String, Object?> p, int i) =>
      _role(p, i) == null && (p['pending'] as List? ?? const []).contains(i);

  void _cell(Map<String, Object?> p, int i, Rect rect, String text) {
    final tone = _role(p, i);
    final muted = _muted(p, i);
    panels.add(
        (rect: rect, tone: tone, muted: muted, pointer: p['pointer'] == i));
    _label(text, rect.center + const Offset(0, 3));
    _tintLast(tone ?? (muted ? 'muted' : null));
  }

  void tiles(Map<String, Object?> p) {
    final rows = p['values'] as List;
    final int columns = rows.first.length;
    final names = [
      for (final row in rows)
        for (final v in row) _short(v),
    ];
    final w = math.max(
      44.0,
      22 + names.map((v) => _measure(v).width).reduce(math.max),
    );
    const h = 44.0;
    final matrix = p['matrix'] == true;
    final pad = matrix ? 14.0 : 2.0;
    final from = p['from'] as List? ?? const [];
    final result = p['result'] as num?;
    // 只在显式写 arcs 时画来源指向结果的弧线（递推一类）；
    // 二分的左右边界等并非“推出结果的来源”，不能自动连线。
    final arcs = p['arcs'] == true &&
        rows.length == 1 &&
        result != null &&
        from.isNotEmpty;
    final lift = arcs ? 26.0 : 0.0;
    final index = p['index'] == true;
    final indexRow = index ? _measure('0').height + 6 : 0.0;
    viewBox = Size(
      w * columns + pad * 2,
      lift + h * rows.length + 4 + indexRow,
    );
    Rect at(int i) => Rect.fromLTWH(
          pad + w * (i % columns) + 2,
          lift + h * (i ~/ columns) + 4,
          w - 4,
          h - 4,
        );
    for (final (i, name) in names.indexed) {
      _cell(p, i, at(i), name);
    }
    if (index) {
      final y = lift + h * rows.length + 4 + indexRow / 2;
      for (var i = 0; i < names.length; i++) {
        if (i ~/ columns != rows.length - 1) continue;
        _label('${i % columns}', Offset(at(i).center.dx, y));
        _tintLast(_role(p, i) ?? 'muted');
      }
    }
    if (arcs) {
      final end = at(result.toInt()).topCenter;
      for (final (k, source) in from.indexed) {
        final start = at((source as num).toInt()).topCenter;
        if (start == end) continue;
        // 三次贝塞尔的峰高约为控制点高度的 0.75，按距离分层避免两条弧重叠。
        final peak =
            math.min(lift + 2, 10 + (end - start).distance * .12 + k * 6);
        final c = peak / .75;
        _path(
          [
            for (var k = 0; k <= 20; k++)
              Offset(
                _bezier(start.dx, start.dx, end.dx, end.dx, k / 20),
                _bezier(start.dy, start.dy - c, end.dy - c, end.dy, k / 20),
              ),
          ],
          _tone(k == 0 ? 'blue' : 'purple'),
          width: 1.8,
        );
      }
    }
    if (matrix) {
      for (final sign in [1, -1]) {
        final x = sign == 1 ? 4.0 : viewBox.width - 4;
        final y0 = lift + 3, y = lift + h * rows.length + 1;
        _path(
          [
            Offset(x + sign * 7, y0),
            Offset(x, y0),
            Offset(x, y),
            Offset(x + sign * 7, y),
          ],
          ink,
          width: 2,
        );
      }
    }
  }

  double _bezier(double a, double b, double c, double d, double t) {
    final u = 1 - t;
    return u * u * u * a +
        3 * u * u * t * b +
        3 * u * t * t * c +
        t * t * t * d;
  }

  void network(Map<String, Object?> p) {
    final names = (p['nodes'] as List).map(_short).toList();
    final edges = [
      for (final e in p['edges'] as List? ?? [])
        (
          (e[0] as num).toInt(),
          (e[1] as num).toInt(),
          (e as List).length > 2 ? e[2] as String : null,
        ),
    ];
    final n = names.length;
    final w = math.max(
      40.0,
      18 + names.map((v) => _measure(v).width).reduce(math.max),
    );
    const h = 40.0;
    final tree = p['tree'] == true;
    final centers = List.filled(n, Offset.zero);
    if (tree) {
      // 叶子各占一列，父节点居于首末子节点之间，兄弟子树的列区间不相交。
      final children = List.generate(n, (_) => <int>[]);
      final roots = {for (var i = 0; i < n; i++) i};
      for (final (a, b, _) in edges) {
        roots.remove(b);
        children[a].add(b);
      }
      var leaves = 0, depth = 0;
      void place(int i, int level) {
        final kids = children[i];
        for (final k in kids) {
          place(k, level + 1);
        }
        final x = kids.isEmpty
            ? (w + 14) * leaves++ + w / 2 + 4
            : (centers[kids.first].dx + centers[kids.last].dx) / 2;
        centers[i] = Offset(x, level * (h + 32) + h / 2 + 4);
        depth = math.max(depth, level);
      }

      place(roots.single, 0);
      viewBox = Size(leaves * (w + 14) - 6, depth * (h + 32) + h + 8);
    } else {
      // 外接圆包住每个节点。下界分别保证相邻节点分离、跨节点的弦不穿第三个节点。
      final r = Offset(w, h).distance / 2 + 5;
      final theta = 2 * math.pi / n;
      final radius = n == 1
          ? 0.0
          : math.max((r + 8) / math.sin(theta / 2), r / (1 - math.cos(theta)));
      viewBox = Size(2 * radius + w + 10, 2 * radius + h + 10);
      for (var i = 0; i < n; i++) {
        centers[i] = viewBox.center(Offset.zero) +
            Offset.fromDirection(i * theta - math.pi / 2, radius);
      }
    }
    Offset port(Offset a, Offset b) {
      final v = b - a;
      return a + v * math.min(w / v.dx.abs(), h / v.dy.abs()) * .5;
    }

    for (final (a, b, tone) in edges) {
      final u = centers[a], v = centers[b];
      final start = tree ? u + const Offset(0, h / 2) : port(u, v);
      final end = tree ? v - const Offset(0, h / 2) : port(v, u);
      if (p['directed'] == true) {
        _arrow(start, end, tone == null ? _series(0) : _tone(tone));
      } else if (tone != null) {
        _path([start, end], _tone(tone), width: 2.2);
      } else {
        _path([start, end], ink.withValues(alpha: .65));
      }
    }
    for (final (i, name) in names.indexed) {
      _cell(
        p,
        i,
        Rect.fromCenter(center: centers[i], width: w, height: h),
        name,
      );
    }
  }
}
