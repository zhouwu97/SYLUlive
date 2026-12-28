part of 'language.dart';

// 数组、索引及引用在求值阶段校验。
extension _Figures on _Runtime {
  double _coordinate(Object? raw, int at) {
    if (raw is! num || !raw.isFinite || raw.abs() > 1e12) {
      fail(at, '坐标必须是绝对值不超过 1e12 的有限数');
    }
    return raw.toDouble();
  }

  List _list(Object? raw, int at, int max, [int min = 0]) {
    if (raw is! List || raw.length < min || raw.length > max) {
      fail(at, '图中数组长度应为 $min 到 $max');
    }
    return raw;
  }

  void _label(Object? value, int at) {
    if (value is num && value.isFinite) return;
    if (value is! String ||
        value.trim().isEmpty ||
        value.length > 32 ||
        value.contains(RegExp(r'[\r\n\u2028\u2029]'))) {
      fail(at, '图中标签须为有限数或不超过 32 字符的单行文本');
    }
  }

  // 保留绘制所需的字符串类型。颜色名是否在调色板内不影响数据交付。
  void _tone(Object? v, int at) {
    if (v is! String) fail(at, '颜色应为字符串');
  }

  // 可选的末尾颜色：[A,B] 或 [A,B,"green"]。
  List _colored(Object? item, int at, int count) {
    final refs = _list(item, at, count + 1, count);
    if (refs.length > count) _tone(refs.last, at);
    return refs.take(count).toList();
  }

  void _validateFigure(String type, Map<String, Object?> p, int at) {
    if (type == 'plane') {
      final points = p['points'];
      if (points is! Map || points.isEmpty || points.length > 32) {
        fail(at, 'plane 需要 1 到 32 个具名点');
      }
      for (final entry in points.entries) {
        _label(entry.key, at);
        for (final v in _list(entry.value, at, 2, 2)) {
          _coordinate(v, at);
        }
      }
      for (final key in [
        'segments',
        'vectors',
        'lengths',
        'circles',
        'angles',
        'polygons',
      ]) {
        final count = key == 'angles' || key == 'polygons' ? 3 : 2;
        for (final item in _list(p[key] ?? [], at, 32)) {
          tick(at, 24);
          final refs = const {'segments', 'vectors', 'lengths'}.contains(key)
              ? _colored(item, at, count)
              : _list(item, at, key == 'polygons' ? 32 : count, count);
          if (key == 'circles') {
            if (!points.containsKey(refs.first) ||
                _coordinate(refs.last, at) <= 0) {
              fail(at, '圆需要已知圆心和正半径');
            }
            continue;
          }
          if (refs.any((name) => !points.containsKey(name)) ||
              refs.toSet().length != refs.length) {
            fail(at, '$key 需要互异的已知点名');
          }
        }
      }
      final tones = p['tones'] ?? {};
      if (tones is! Map || tones.length > 32) fail(at, 'tones 应为点名到颜色的映射');
      for (final e in tones.entries) {
        if (!points.containsKey(e.key)) fail(at, 'tones 需要已知点名');
        _tone(e.value, at);
      }
      return;
    }
    for (final key in ['tree', 'directed', 'matrix', 'index', 'arcs']) {
      if (p.containsKey(key) && p[key] is! bool) fail(at, '$key 应为布尔值');
    }
    final int count;
    if (type == 'tiles') {
      final rows = _list(p['values'], at, 16, 1);
      final columns = _list(rows.first, at, 16, 1).length;
      count = rows.length * columns;
      if (count > 128) fail(at, '网格最多 128 格');
      for (final row in rows) {
        for (final v in _list(row, at, columns, columns)) {
          _label(v, at);
        }
      }
    } else {
      final nodes = _list(p['nodes'], at, p['tree'] == true ? 32 : 16, 1);
      count = nodes.length;
      for (final name in nodes) {
        _label(name, at);
      }
    }
    tick(at, count * 64);
    int index(Object? v) {
      if (v is! num || !v.isFinite || v < 0 || v >= count || v != v.toInt()) {
        fail(at, '下标越界，合法整数为 0 到 ${count - 1}');
      }
      return v.toInt();
    }

    for (final key in ['pointer', 'result', 'focus']) {
      if (p[key] != null) index(p[key]);
    }
    for (final key in ['highlight', 'pending']) {
      for (final v in _list(p[key] ?? [], at, count)) {
        index(v);
      }
    }
    for (final v in _list(p['from'] ?? [], at, 2)) {
      index(v);
    }
    final tones = p['tones'] ?? {};
    if (tones is! Map || tones.length > count) fail(at, 'tones 应为下标到颜色的映射');
    for (final e in tones.entries) {
      index(num.tryParse('${e.key}'));
      _tone(e.value, at);
    }
    if (type != 'network') return;
    final parents = List.filled(count, -1);
    final seen = <(int, int)>{};
    for (final e in _list(p['edges'] ?? [], at, 64)) {
      final pair = _colored(e, at, 2);
      final a = index(pair[0]), b = index(pair[1]);
      if (a == b || !seen.add((a, b)) || seen.contains((b, a))) {
        fail(at, '不支持自环或重复连边');
      }
      if (p['tree'] == true) {
        if (parents[b] != -1) fail(at, '树节点不能有多个父节点');
        parents[b] = a;
      }
    }
    if (p['tree'] == true) {
      if (parents.where((v) => v < 0).length != 1) fail(at, '树须有且仅有一个根');
      for (var i = 0; i < count; i++) {
        var j = i;
        for (var step = 0; j >= 0; step++) {
          if (step >= count) fail(at, '树中不能有环');
          j = parents[j];
        }
      }
    }
  }
}
