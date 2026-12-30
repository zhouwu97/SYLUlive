part of 'figure_view.dart';

final _commandSlashes = RegExp(r'(?<!\\)\\+(?=[A-Za-z])');

String _normalize(String source) {
  var doubled = false;
  for (final run in _commandSlashes.allMatches(source)) {
    final count = run.end - run.start;
    if (count.isOdd) return source;
    // 多转义一层时，四条反斜杠是矩阵换行。换行后可能直接跟字母，
    // 也可能再跟两条反斜杠引出的命令。
    if (count % 4 == 2) doubled = true;
  }
  return doubled ? source.replaceAll(r'\\', r'\') : source;
}

final _unsafe = RegExp(
  r'\\(?:def|gdef|newcommand|includegraphics|href|rule|kern|hspace|raisebox)',
);

/// 先限制原文长度，再检查归一后的公式。
String? prepareFigureTex(String source) {
  if (source.length > 2000) return null;
  final tex = _normalize(source);
  if (_unsafe.hasMatch(tex)) return null;
  if ('{'.allMatches(tex).length > 48) {
    return null;
  }
  return tex;
}

Color figureSeriesColor(String? token, {required bool dark}) => switch (token) {
      'blue' => dark ? const Color(0xFF7EB0F7) : const Color(0xFF346BD9),
      'teal' => dark ? const Color(0xFF4CC4AC) : const Color(0xFF36A18C),
      'purple' => dark ? const Color(0xFFB59AF2) : const Color(0xFF7A55D3),
      'orange' => dark ? const Color(0xFFF0A35A) : const Color(0xFFC9731E),
      'green' => dark ? const Color(0xFF4CC4AC) : const Color(0xFF149478),
      'red' => dark ? const Color(0xFFFF8995) : const Color(0xFFBB3444),
      _ => (token?.startsWith('#') == true ? parseSvgColor(token) : null) ??
          (dark ? const Color(0xFFA7ADBA) : const Color(0xFF9299A6)),
    };

Color _secondary(BuildContext context) {
  final t = AppThemeTokens.of(context);
  return Color.lerp(t.textSecondary, t.textPrimary, .25)!;
}

/// 在卡片底上为数据标签和读数提供更深的浅色模式文字和更亮的深色模式文字。
Color figureTextColor(String? token, {required bool dark}) => switch (token) {
      'blue' => dark ? const Color(0xFFA5C9FF) : const Color(0xFF204FA9),
      'teal' => dark ? const Color(0xFF7FDCCB) : const Color(0xFF1C6E5F),
      'purple' => dark ? const Color(0xFFCDB7FF) : const Color(0xFF6235B1),
      'orange' => dark ? const Color(0xFFFFC58B) : const Color(0xFF914408),
      'green' => dark ? const Color(0xFF81E2CE) : const Color(0xFF08614E),
      'red' => dark ? const Color(0xFFFFADB5) : const Color(0xFF982031),
      _ => (token?.startsWith('#') == true ? parseSvgColor(token) : null) ??
          (dark ? const Color(0xFFC3C8D0) : const Color(0xFF4B5363)),
    };

/// 数字保留指定精度内的有效小数，字符串原样。
String figureDisplay(Object? v, {int digits = 2}) {
  if (v is num) {
    final d = v.toDouble();
    if ((d - d.roundToDouble()).abs() < 1e-9) return '${d.round()}';
    var s = formatFigureNumber(d, digits: digits);
    if (s.contains('.')) {
      s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
    }
    return s;
  }
  return '$v';
}

String formatFigureNumber(double value, {int digits = 1}) =>
    value.toStringAsFixed(digits.clamp(0, 6));
bool _sameValue(Object? a, Object? b) {
  if (a == b) return true;
  if (a is List && b is List && a.length == b.length) {
    for (var i = 0; i < a.length; i++) {
      if (!_sameValue(a[i], b[i])) return false;
    }
    return true;
  }
  if (a is Map && b is Map && a.length == b.length) {
    return a.keys.every((k) => b.containsKey(k) && _sameValue(a[k], b[k]));
  }
  return false;
}

double? _number(Object? value) => figureNumber(value);

extension _Props on FigureNode {
  String str(String key, [String fallback = '']) =>
      props[key] is String ? props[key] as String : fallback;
  double? dim(String key, [double? parent]) {
    final raw = props[key];
    if (raw is String && raw.endsWith('%')) {
      final percent = _number(raw.substring(0, raw.length - 1));
      if (parent == null || !parent.isFinite || percent == null) return null;
      return parent * percent.clamp(0, 100) / 100;
    }
    return _number(
      raw is String && raw.endsWith('px')
          ? raw.substring(0, raw.length - 2)
          : raw,
    )?.clamp(0, 2000);
  }

  String get content =>
      text.isNotEmpty ? text : figureDisplay(props['value'] ?? '', digits: 4);
}

Color? _color(BuildContext context, Object? raw, {bool foreground = false}) {
  if (raw is! String || raw.length > 100) return null;
  final theme = Theme.of(context);
  final dark = theme.brightness == Brightness.dark;
  final token = switch (raw) {
    'success' => 'green',
    'danger' => 'red',
    'warning' => 'orange',
    _ => raw,
  };
  if (figureColors.contains(token)) {
    return foreground
        ? figureTextColor(token, dark: dark)
        : figureSeriesColor(token, dark: dark);
  }
  switch (token) {
    case 'currentColor':
    case 'default':
      return AppThemeTokens.of(context).textPrimary;
    case 'secondary':
      return AppThemeTokens.of(context).textSecondary;
    case 'surface-secondary':
      return dark ? const Color(0xff2b3038) : const Color(0xfff3f4f6);
    case 'surface-tertiary':
      return dark ? const Color(0xff3b414b) : const Color(0xffe5e7eb);
    case 'transparent':
      return Colors.transparent;
  }
  final color = parseSvgColor(token);
  if (color == null) return null;
  final hsl = HSLColor.fromColor(color);
  if (foreground && dark && hsl.lightness < .50) {
    return hsl.withLightness(.73).toColor();
  }
  if (!foreground && dark && hsl.lightness > .88) {
    return hsl.withLightness(.23).toColor();
  }
  return color;
}
