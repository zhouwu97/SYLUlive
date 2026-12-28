part of 'language.dart';

const figureChartTypes = {'bar', 'line', 'area', 'pie', 'donut', 'radar'};

typedef FigureChartSeries = ({String label, List<double?> values});

/// 图表的唯一数据入口。求值、复制和绘制读同一份结果，
/// 不合法时抛出带字段名的 [FormatException]，不猜测、不补数。
class FigureChartData {
  const FigureChartData._({
    required this.type,
    required this.axisLabel,
    required this.labels,
    required this.series,
    required this.title,
    required this.unit,
    required this.digits,
    required this.stacked,
    required this.range,
    required this.height,
  });

  final String type, title, unit, axisLabel;
  final List<String> labels;
  final List<FigureChartSeries> series;
  final int? digits;
  final bool stacked;
  final (double, double)? range;
  final double height;

  bool get round => type == 'pie' || type == 'donut';

  static const maxSeries = 5, maxPoints = 400, maxBars = 60, maxSlices = 6;

  static Never _bad(String message) => throw FormatException(message);

  static String _name(Object? v, String field) {
    if (v is num && !v.isFinite) _bad('$field 应为有限数或文字');
    final s = v is num
        ? (v == v.roundToDouble() && v.abs() < 1e15 ? '${v.round()}' : '$v')
        : v is String
            ? v.trim()
            : '';
    if (s.isEmpty || s.length > 256) _bad('$field 需要 1 至 256 字的名称');
    return s;
  }

  /// null 表示缺数，图上断开，不当作零。文件里的数字可能仍是字符串。
  static double? _value(Object? v, String field) {
    if (v == null || v is String && v.trim().isEmpty) return null;
    final n = v is num
        ? v.toDouble()
        : v is String
            ? double.tryParse(v.trim())
            : null;
    if (n == null || !n.isFinite) _bad('$field 应为有限数或 null');
    return n;
  }

  static bool _numeric(Object? v) =>
      v is num || v is String && double.tryParse(v.trim()) != null;

  static bool _empty(Object? v) => v == null || v is String && v.trim().isEmpty;

  factory FigureChartData.read(Map<String, Object?> p) {
    final type = p['type'] ?? 'bar';
    if (type is! String || !figureChartTypes.contains(type)) {
      _bad(
        'type 应为 ${figureChartTypes.join('、')}'
        '${type == 'scatter' ? '，散点请用 plot' : ''}',
      );
    }
    for (final key in ['title', 'unit']) {
      if (p[key] != null && p[key] is! String) _bad('$key 应为字符串');
    }
    final stacked = p['stacked'] ?? false;
    if (stacked is! bool) _bad('stacked 应为布尔值');
    final digits = p['digits'];
    if (digits != null &&
        (digits is! num || digits < 0 || digits > 6 || digits % 1 != 0)) {
      _bad('digits 应为 0 至 6 的整数');
    }
    final height = p['height'] ?? 190;
    if (height is! num || !height.isFinite) _bad('height 应为数值');

    final labels = <String>[];
    final series = <FigureChartSeries>[];
    final data = p['data'], raw = p['series'];
    final axis = p['x'];
    var axisLabel = axis is String && axis.trim().isNotEmpty ? axis : '项目';
    if (raw != null && raw is! List) _bad('series 应为数组');
    if (raw is List && raw.length > maxSeries) _bad('series 最多 $maxSeries 组');
    if (data != null) {
      axisLabel = _table(data, axis, raw as List?, labels, series) ?? axisLabel;
    } else {
      final names = p['labels'];
      if (names is! List || names.isEmpty) _bad('需要 data，或 labels 与 series');
      if (names.length > maxPoints) _bad('labels 最多 $maxPoints 项，请先汇总');
      labels.addAll([for (final v in names) _name(v, 'labels')]);
      for (final (i, s) in (raw as List? ?? const []).indexed) {
        if (s is! Map || s['values'] is! List) {
          _bad('series[$i] 应为 {label,values}');
        }
        final values = s['values'] as List;
        if (values.length != labels.length) {
          _bad('series[$i].values 应与 labels 等长');
        }
        series.add((
          label: _name(s['label'] ?? '数值', 'series[$i].label'),
          values: [
            for (final (j, v) in values.indexed)
              _value(v, 'series[$i].values[$j]'),
          ],
        ));
      }
    }
    if (labels.isEmpty) _bad('没有可画的数据');
    if (series.isEmpty || series.length > maxSeries) {
      _bad('需要 1 至 $maxSeries 组数据，更多组请合并或分图');
    }
    if (series.every((s) => s.values.every((v) => v == null))) {
      _bad('没有可画的数值');
    }
    final negative = series.any((s) => s.values.any((v) => v != null && v < 0));
    switch (type) {
      case 'pie' || 'donut':
        if (series.length != 1) _bad('$type 只接受一组数据');
        if (negative) _bad('$type 不接受负数');
        if (series.single.values.every((v) => (v ?? 0) == 0)) {
          _bad('$type 需要大于零的数值');
        }
        if (!series.single.values.nonNulls
            .fold<double>(0, (a, b) => a + b)
            .isFinite) {
          _bad('$type 合计超出数值范围，请换算单位');
        }
        _fold(labels, series);
      case 'radar':
        if (labels.length < 3 || labels.length > 8) _bad('radar 需要 3 至 8 项');
        if (negative) _bad('radar 不接受负数');
        if (series.any((s) => s.values.contains(null))) _bad('radar 不能缺数');
      case 'bar':
        if (labels.length > maxBars) {
          _bad('柱图最多 $maxBars 项，更长的序列请用 line');
        }
      default:
        if (labels.length > maxPoints) _bad('最多 $maxPoints 个点');
    }
    return FigureChartData._(
      type: type,
      axisLabel: axisLabel,
      labels: List.unmodifiable(labels),
      series: List.unmodifiable(series),
      title: (p['title'] as String? ?? '').trim(),
      unit: (p['unit'] as String? ?? '').trim(),
      digits: (digits as num?)?.toInt(),
      stacked:
          stacked && (type == 'bar' || type == 'area') && series.length > 1,
      range: _range(p['y']),
      height: height.toDouble().clamp(120, 360),
    );
  }

  static (double, double)? _range(Object? v) {
    if (v == null) return null;
    if (v is! List || v.length != 2) _bad('y 应为 [最小,最大]');
    final a = _value(v[0], 'y[0]'), b = _value(v[1], 'y[1]');
    if (a == null || b == null || b <= a) _bad('y 应为递增的 [最小,最大]');
    return (a, b);
  }

  static String? _table(
    Object data,
    Object? x,
    List? raw,
    List<String> labels,
    List<FigureChartSeries> series,
  ) {
    // {语文:12,数学:20} 直接当作一组，常见于统计结果。
    if (data is Map) {
      if (data.isEmpty) _bad('data 没有内容');
      if (data.length > maxPoints) _bad('data 最多 $maxPoints 项，请先汇总');
      if (raw != null && raw.length > 1) _bad('键值表只能指定一组 series');
      final first = raw?.firstOrNull;
      labels.addAll([for (final k in data.keys) _name(k, 'data')]);
      series.add((
        label: first is Map
            ? _name(first['label'] ?? '数值', 'series[0].label')
            : first is String
                ? _name(first, 'series[0]')
                : '数值',
        values: [
          for (final e in data.entries) _value(e.value, 'data.${e.key}'),
        ],
      ));
      return null;
    }
    if (data is! List || data.isEmpty) _bad('data 应为非空的行数组');
    if (data.length > maxPoints) _bad('data 最多 $maxPoints 行，请先汇总');
    if (!data.every((r) => r is Map)) {
      _bad('data 每行应为对象，如 {月份:"1月",数量:3}');
    }
    final rows = data.cast<Map>();
    final keys = <String>{};
    for (final r in rows) {
      for (final key in r.keys) {
        if (key is! String) _bad('data 列名应为文字');
        keys.add(key);
        if (keys.length > maxPoints) _bad('data 列数过多，请先选列');
      }
    }
    if (keys.isEmpty) _bad('data 里没有列');
    final known = keys.take(8).join('、');
    if (x != null && (x is! String || !keys.contains(x))) {
      _bad('x 应为 data 里的列名，可用 $known');
    }
    final axis = x as String? ??
        keys.firstWhere(
          (k) => rows.any((r) => !_empty(r[k]) && !_numeric(r[k])),
          orElse: () => keys.first,
        );
    final picked = <({String key, String label})>[];
    if (raw == null || raw.isEmpty) {
      for (final k in keys) {
        if (k == axis) continue;
        final filled = rows.where((r) => !_empty(r[k]));
        if (filled.isNotEmpty && filled.every((r) => _numeric(r[k]))) {
          picked.add((key: k, label: _name(k, 'data 列名')));
        }
      }
      if (picked.isEmpty) _bad('data 里没有数值列');
      if (picked.length > maxSeries) {
        _bad('数值列超过 $maxSeries 个，请用 series 选列');
      }
    } else {
      for (final (i, s) in raw.indexed) {
        final key = s is Map ? s['key'] ?? s['label'] : s;
        if (key is! String || !keys.contains(key)) {
          _bad('series[$i] 应为 data 里的列名，可用 $known');
        }
        picked.add((
          key: key,
          label: _name(s is Map ? s['label'] ?? key : key, 'series[$i].label'),
        ));
      }
    }
    for (final (i, r) in rows.indexed) {
      final name = r[axis];
      labels.add(_empty(name) ? '第 ${i + 1} 行' : _name(name, axis));
    }
    for (final s in picked) {
      series.add((
        label: s.label,
        values: [
          for (final (i, r) in rows.indexed)
            _value(r[s.key], 'data[$i].${s.key}'),
        ],
      ));
    }
    return axis;
  }

  // 扇区过多无法分辨。按大小保留前五项，其余合并并在名称中写明。
  static void _fold(List<String> labels, List<FigureChartSeries> series) {
    final s = series.single;
    final order = [
      for (var i = 0; i < labels.length; i++)
        if ((s.values[i] ?? 0) > 0) i,
    ];
    final many = order.length > maxSlices;
    if (many) {
      order.sort((a, b) {
        final byValue = s.values[b]!.compareTo(s.values[a]!);
        return byValue == 0 ? a.compareTo(b) : byValue;
      });
    }
    final kept = many ? order.take(maxSlices - 1).toList() : order;
    final rest = order.skip(kept.length).toList();
    final names = [
      for (final i in kept) labels[i],
      if (rest.isNotEmpty) '其他 ${rest.length} 项',
    ];
    final values = <double?>[
      for (final i in kept) s.values[i],
      if (rest.isNotEmpty) rest.fold<double>(0, (n, i) => n + s.values[i]!),
    ];
    labels
      ..clear()
      ..addAll(names);
    series[0] = (label: s.label, values: values);
  }
}
