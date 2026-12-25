import 'dart:math' as math;
import 'dart:ui' show Color;

/// OKLCH：明度 [l]（0～1）、彩度 [c]、色相 [h]（度）。和 HSL 不同，同一个明度下
/// 黄色和蓝色看起来一样亮，统一课程块深浅、按色相铺色板都用它。
typedef Oklch = ({double l, double c, double h});

double _linear(double v) =>
    v <= .04045 ? v / 12.92 : math.pow((v + .055) / 1.055, 2.4).toDouble();
double _gamma(double v) =>
    v <= .0031308 ? v * 12.92 : 1.055 * math.pow(v, 1 / 2.4) - .055;
double _cbrt(double x) =>
    x < 0 ? -math.pow(-x, 1 / 3).toDouble() : math.pow(x, 1 / 3).toDouble();

Oklch toOklch(Color color) {
  final r = _linear(color.r), g = _linear(color.g), b = _linear(color.b);
  final l = _cbrt(.4122214708 * r + .5363325363 * g + .0514459929 * b);
  final m = _cbrt(.2119034982 * r + .6806995451 * g + .1073969566 * b);
  final s = _cbrt(.0883024619 * r + .2817188376 * g + .6299787005 * b);
  final lightness = .2104542553 * l + .793617785 * m - .0040720468 * s;
  final a = 1.9779984951 * l - 2.428592205 * m + .4505937099 * s;
  final bb = .0259040371 * l + .7827717662 * m - .808675766 * s;
  return (
    l: lightness,
    c: math.sqrt(a * a + bb * bb),
    h: (math.atan2(bb, a) * 180 / math.pi + 360) % 360,
  );
}

/// 超出 sRGB 时只降彩度，明度和色相不变。
Color fromOklch(double l, double c, double h, {double alpha = 1}) {
  final rad = h * math.pi / 180;
  for (var chroma = c; ; chroma -= .004) {
    if (chroma < 0) chroma = 0;
    final a = chroma * math.cos(rad), b = chroma * math.sin(rad);
    final lc = math.pow(l + .3963377774 * a + .2158037573 * b, 3).toDouble();
    final mc = math.pow(l - .1055613458 * a - .0638541728 * b, 3).toDouble();
    final sc = math.pow(l - .0894841775 * a - 1.291485548 * b, 3).toDouble();
    final rgb = [
      4.0767416621 * lc - 3.3077115913 * mc + .2309699292 * sc,
      -1.2684380046 * lc + 2.6097574011 * mc - .3413193965 * sc,
      -.0041960863 * lc - .7034186147 * mc + 1.707614701 * sc,
    ];
    if (chroma == 0 || rgb.every((v) => v >= -.0005 && v <= 1.0005)) {
      final [r, g, bl] = [for (final v in rgb) _gamma(v.clamp(0, 1))];
      return Color.from(alpha: alpha, red: r, green: g, blue: bl);
    }
  }
}

/// WCAG 对比度，1～21。
double contrastRatio(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + .05) / (math.min(x, y) + .05);
}

/// `#RRGGBB`；其他写法（旧版存的颜色名、`auto` 等）返回空。
Color? parseHexColor(Object? value) {
  if (value is! String || !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value)) {
    return null;
  }
  return Color(0xFF000000 | int.parse(value.substring(1), radix: 16));
}

String hexColor(Color c) =>
    '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
