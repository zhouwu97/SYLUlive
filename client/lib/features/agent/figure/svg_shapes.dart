import 'dart:math' as math;
import 'dart:ui' show Color;

/// 纯静态白名单 SVG 文档。严格拦截脚本、事件、外链、外部图片与嵌入 HTML。
class SafeSvgDocument {
  const SafeSvgDocument({
    required this.minX,
    required this.minY,
    required this.width,
    required this.height,
    required this.fitMinX,
    required this.fitMinY,
    required this.fitWidth,
    required this.fitHeight,
    required this.nodes,
    required this.markers,
    this.title,
    this.description,
  });

  final double minX, minY, width, height;
  final double fitMinX, fitMinY, fitWidth, fitHeight;
  final List<SafeSvgNode> nodes;
  final Map<String, SafeSvgMarker> markers;
  final String? title, description;

  /// 用于多轮对话上下文摘要和无障碍朗读的可见文字，不暴露原始 XML。
  List<String> get labels {
    final out = <String>[];
    void visit(List<SafeSvgNode> list) {
      for (final node in list) {
        if (node is SafeSvgText) {
          final t = node.fullText.trim();
          if (t.isNotEmpty) out.add(t);
        } else if (node is SafeSvgGroup) {
          visit(node.children);
        }
      }
    }

    visit(nodes);
    return out;
  }

  String get semanticSummary {
    final parts = <String>[];
    if (title != null && title!.trim().isNotEmpty) {
      parts.add(title!.trim());
    }
    if (description != null && description!.trim().isNotEmpty) {
      parts.add(description!.trim());
    }
    final seen = <String>{...parts};
    for (final label in labels) {
      if (seen.add(label)) parts.add(label);
      if (parts.length >= 14) break;
    }
    final joined = parts.join(' · ');
    if (joined.isEmpty) return '示意图';
    return joined.runes.length > 260
        ? '${String.fromCharCodes(joined.runes.take(260))}…'
        : joined;
  }
}

class SafeSvgMarker {
  const SafeSvgMarker({
    required this.id,
    required this.minX,
    required this.minY,
    required this.viewWidth,
    required this.viewHeight,
    required this.refX,
    required this.refY,
    required this.markerWidth,
    required this.markerHeight,
    required this.orient,
    required this.nodes,
  });

  final String id;
  final double minX, minY, viewWidth, viewHeight;
  final double refX, refY, markerWidth, markerHeight;
  final String orient; // 'auto' | 'auto-start-reverse' | numeric degrees
  final List<SafeSvgNode> nodes;
}

class SafeSvgStyle {
  const SafeSvgStyle({
    this.fill,
    this.fillNone = false,
    this.stroke,
    this.strokeNone = false,
    this.strokeWidth,
    this.strokeDasharray,
    this.strokeLinecap,
    this.strokeLinejoin,
    this.opacity = 1.0,
    this.fillOpacity = 1.0,
    this.strokeOpacity = 1.0,
    this.fontSize,
    this.fontWeight,
    this.textAnchor,
    this.dominantBaseline,
    this.markerStart,
    this.markerEnd,
    this.fillContextStroke = false,
    this.strokeContextStroke = false,
  });

  final Color? fill, stroke;
  final bool fillNone, strokeNone;
  final double? strokeWidth, fontSize;
  final List<double>? strokeDasharray;
  final String? strokeLinecap, strokeLinejoin;
  final double opacity, fillOpacity, strokeOpacity;
  final int? fontWeight;
  final String? textAnchor, dominantBaseline;
  final String? markerStart, markerEnd;
  final bool fillContextStroke, strokeContextStroke;

  SafeSvgStyle inheritFrom(SafeSvgStyle parent) => SafeSvgStyle(
        fill: fillNone
            ? null
            : (fill ?? (fillContextStroke ? null : parent.fill)),
        fillNone:
            fillNone || (fill == null && !fillContextStroke && parent.fillNone),
        stroke: strokeNone
            ? null
            : (stroke ?? (strokeContextStroke ? null : parent.stroke)),
        strokeNone: strokeNone ||
            (stroke == null && !strokeContextStroke && parent.strokeNone),
        strokeWidth: strokeWidth ?? parent.strokeWidth,
        strokeDasharray: strokeDasharray ?? parent.strokeDasharray,
        strokeLinecap: strokeLinecap ?? parent.strokeLinecap,
        strokeLinejoin: strokeLinejoin ?? parent.strokeLinejoin,
        opacity: opacity,
        fillOpacity: fillOpacity * parent.fillOpacity,
        strokeOpacity: strokeOpacity * parent.strokeOpacity,
        fontSize: fontSize ?? parent.fontSize,
        fontWeight: fontWeight ?? parent.fontWeight,
        textAnchor: textAnchor ?? parent.textAnchor,
        dominantBaseline: dominantBaseline ?? parent.dominantBaseline,
        markerStart: markerStart,
        markerEnd: markerEnd,
        fillContextStroke: fillContextStroke ||
            (fill == null && !fillNone && parent.fillContextStroke),
        strokeContextStroke: strokeContextStroke ||
            (stroke == null && !strokeNone && parent.strokeContextStroke),
      );
}

sealed class SafeSvgTransform {
  const SafeSvgTransform();
}

class SafeSvgTranslate extends SafeSvgTransform {
  const SafeSvgTranslate(this.dx, this.dy);
  final double dx, dy;
}

class SafeSvgRotate extends SafeSvgTransform {
  const SafeSvgRotate(this.degrees, [this.cx = 0, this.cy = 0]);
  final double degrees, cx, cy;
}

class SafeSvgScale extends SafeSvgTransform {
  const SafeSvgScale(this.sx, this.sy);
  final double sx, sy;
}

sealed class SafeSvgNode {
  const SafeSvgNode({required this.style, required this.transforms});
  final SafeSvgStyle style;
  final List<SafeSvgTransform> transforms;
}

class SafeSvgGroup extends SafeSvgNode {
  const SafeSvgGroup({
    required super.style,
    required super.transforms,
    required this.children,
  });
  final List<SafeSvgNode> children;
}

class SafeSvgRect extends SafeSvgNode {
  const SafeSvgRect({
    required super.style,
    required super.transforms,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.rx = 0,
    this.ry = 0,
  });
  final double x, y, width, height, rx, ry;
}

class SafeSvgCircle extends SafeSvgNode {
  const SafeSvgCircle({
    required super.style,
    required super.transforms,
    required this.cx,
    required this.cy,
    required this.r,
  });
  final double cx, cy, r;
}

class SafeSvgEllipse extends SafeSvgNode {
  const SafeSvgEllipse({
    required super.style,
    required super.transforms,
    required this.cx,
    required this.cy,
    required this.rx,
    required this.ry,
  });
  final double cx, cy, rx, ry;
}

class SafeSvgLine extends SafeSvgNode {
  const SafeSvgLine({
    required super.style,
    required super.transforms,
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
  });
  final double x1, y1, x2, y2;
}

class SafeSvgPoly extends SafeSvgNode {
  const SafeSvgPoly({
    required super.style,
    required super.transforms,
    required this.points,
    required this.closed,
  });
  final List<(double, double)> points;
  final bool closed;
}

class SafeSvgPath extends SafeSvgNode {
  SafeSvgPath({
    required super.style,
    required super.transforms,
    required this.d,
  }) : parsed = parseSvgPathData(d);
  final String d;
  final ParsedSvgPath parsed;
}

class SafeSvgTspan {
  const SafeSvgTspan({
    required this.text,
    required this.style,
    this.x,
    this.y,
    this.dx = 0,
    this.dy = 0,
  });
  final String text;
  final SafeSvgStyle style;
  final double? x, y;
  final double dx, dy;
}

class SafeSvgText extends SafeSvgNode {
  const SafeSvgText({
    required super.style,
    required super.transforms,
    required this.x,
    required this.y,
    required this.spans,
  });
  final double x, y;
  final List<SafeSvgTspan> spans;

  String get fullText => spans.map((s) => s.text).join(' ').trim();
}

List<double> _parseNumberList(String raw) => [
      for (final m in RegExp(
        r'[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?',
      ).allMatches(raw))
        if (double.tryParse(m[0]!) case final double v when v.isFinite) v,
    ];

List<SafeSvgTransform>? parseSafeSvgTransforms(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  final out = <SafeSvgTransform>[];
  final pattern = RegExp(r'([a-zA-Z]+)\s*\(([^)]*)\)');
  var consumed = 0;
  for (final m in pattern.allMatches(raw)) {
    final gap = raw.substring(consumed, m.start).trim();
    if (gap.isNotEmpty && gap != ',') return null;
    consumed = m.end;
    final fn = m[1]!.toLowerCase();
    final nums = _parseNumberList(m[2]!);
    switch (fn) {
      case 'translate':
        if (nums.isEmpty || nums.length > 2) return null;
        out.add(SafeSvgTranslate(nums[0], nums.length == 2 ? nums[1] : 0));
      case 'rotate':
        if (nums.isEmpty || (nums.length != 1 && nums.length != 3)) return null;
        out.add(
          SafeSvgRotate(
            nums[0],
            nums.length == 3 ? nums[1] : 0,
            nums.length == 3 ? nums[2] : 0,
          ),
        );
      case 'scale':
        if (nums.isEmpty || nums.length > 2) return null;
        out.add(SafeSvgScale(nums[0], nums.length == 2 ? nums[1] : nums[0]));
      default:
        return null;
    }
  }
  if (raw.substring(consumed).trim().isNotEmpty) return null;
  return out;
}

Color? parseSvgColor(String? raw) {
  if (raw == null) return null;
  final s = raw.trim().toLowerCase();
  if (s.isEmpty || s == 'none' || s == 'transparent' || s == 'inherit') {
    return null;
  }
  if (s.startsWith('#')) {
    final hex = s.substring(1);
    if (hex.length == 3) {
      final r = int.tryParse('${hex[0]}${hex[0]}', radix: 16);
      final g = int.tryParse('${hex[1]}${hex[1]}', radix: 16);
      final b = int.tryParse('${hex[2]}${hex[2]}', radix: 16);
      if (r != null && g != null && b != null) {
        return Color.fromARGB(255, r, g, b);
      }
    } else if (hex.length == 6) {
      final v = int.tryParse(hex, radix: 16);
      if (v != null) return Color(0xFF000000 | v);
    } else if (hex.length == 8) {
      final rgb = int.tryParse(hex.substring(0, 6), radix: 16);
      final a = int.tryParse(hex.substring(6, 8), radix: 16);
      if (rgb != null && a != null) return Color((a << 24) | rgb);
    }
    return null;
  }
  final rgbMatch = RegExp(
    r'^rgba?\(\s*([0-9.]+)\s*,\s*([0-9.]+)\s*,\s*([0-9.]+)(?:\s*,\s*([0-9.]+))?\s*\)$',
  ).firstMatch(s);
  if (rgbMatch != null) {
    final r = double.tryParse(rgbMatch[1]!)?.round().clamp(0, 255);
    final g = double.tryParse(rgbMatch[2]!)?.round().clamp(0, 255);
    final b = double.tryParse(rgbMatch[3]!)?.round().clamp(0, 255);
    final a = rgbMatch[4] == null
        ? 255
        : ((double.tryParse(rgbMatch[4]!) ?? 1.0).clamp(0.0, 1.0) * 255)
            .round();
    if (r != null && g != null && b != null) {
      return Color.fromARGB(a, r, g, b);
    }
  }
  return _namedColors[s];
}

const _namedColors = <String, Color>{
  'black': Color(0xFF000000),
  'white': Color(0xFFFFFFFF),
  'gray': Color(0xFF6B7280),
  'grey': Color(0xFF6B7280),
  'lightgray': Color(0xFFE5E7EB),
  'lightgrey': Color(0xFFE5E7EB),
  'darkgray': Color(0xFF4B5563),
  'darkgrey': Color(0xFF4B5563),
  'silver': Color(0xFFD1D5DB),
  'red': Color(0xFFDC2626),
  'crimson': Color(0xFFDC2626),
  'orange': Color(0xFFEA580C),
  'amber': Color(0xFFD97706),
  'yellow': Color(0xFFCA8A04),
  'green': Color(0xFF16A34A),
  'emerald': Color(0xFF059669),
  'teal': Color(0xFF0D9488),
  'cyan': Color(0xFF0891B2),
  'blue': Color(0xFF2563EB),
  'royalblue': Color(0xFF2563EB),
  'dodgerblue': Color(0xFF2563EB),
  'steelblue': Color(0xFF3B82F6),
  'navy': Color(0xFF1E3A8A),
  'indigo': Color(0xFF4F46E5),
  'purple': Color(0xFF7C3AED),
  'violet': Color(0xFF7C3AED),
  'pink': Color(0xFFDB2777),
  'brown': Color(0xFF92400E),
  'lightblue': Color(0xFFDBEAFE),
  'lightgreen': Color(0xFFDCFCE7),
  'lightyellow': Color(0xFFFEF9C3),
  'lightcoral': Color(0xFFFEE2E2),
};

class ParsedSvgPath {
  const ParsedSvgPath({
    required this.commands,
    this.startPoint,
    this.startAngle,
    this.endPoint,
    this.endAngle,
  });

  final List<SvgPathCommand> commands;
  final (double, double)? startPoint, endPoint;
  final double? startAngle, endAngle;
}

sealed class SvgPathCommand {
  const SvgPathCommand();
}

class SvgMoveTo extends SvgPathCommand {
  const SvgMoveTo(this.x, this.y);
  final double x, y;
}

class SvgLineTo extends SvgPathCommand {
  const SvgLineTo(this.x, this.y);
  final double x, y;
}

class SvgCubicTo extends SvgPathCommand {
  const SvgCubicTo(this.x1, this.y1, this.x2, this.y2, this.x, this.y);
  final double x1, y1, x2, y2, x, y;
}

class SvgQuadTo extends SvgPathCommand {
  const SvgQuadTo(this.x1, this.y1, this.x, this.y);
  final double x1, y1, x, y;
}

class SvgArcTo extends SvgPathCommand {
  const SvgArcTo(
    this.rx,
    this.ry,
    this.rotation,
    this.largeArc,
    this.clockwise,
    this.x,
    this.y,
  );
  final double rx, ry, rotation, x, y;
  final bool largeArc, clockwise;
}

class SvgClosePath extends SvgPathCommand {
  const SvgClosePath();
}

/// 完整解析标准 SVG path `d` 字符串（支持 M/L/H/V/C/S/Q/T/A/Z 及相对小写命令）。
ParsedSvgPath parseSvgPathData(String d) {
  final tokens = RegExp(
    r'[MmLlHhVvCcSsQqTtAaZz]|[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?',
  ).allMatches(d).map((m) => m[0]!).toList();

  final cmds = <SvgPathCommand>[];
  var idx = 0;
  var cx = 0.0, cy = 0.0;
  var sx = 0.0, sy = 0.0;
  double? lastCpx, lastCpy;
  String? lastCmd;
  (double, double)? firstStart, lastEnd;
  double? firstAngle, lastAngle;

  void recordSegment(double x0, double y0, double x1, double y1) {
    final dx = x1 - x0, dy = y1 - y0;
    if (dx * dx + dy * dy < 1e-9) return;
    final a = math.atan2(dy, dx);
    firstStart ??= (x0, y0);
    firstAngle ??= a;
    lastEnd = (x1, y1);
    lastAngle = a;
  }

  bool isNum(int at) =>
      at < tokens.length && !RegExp(r'^[A-Za-z]$').hasMatch(tokens[at]);
  double nextNum() {
    final value = double.parse(tokens[idx++]);
    if (!value.isFinite || value.abs() > 100000) throw const FormatException();
    return value;
  }

  bool nextFlag() => switch (nextNum()) {
        0 => false,
        1 => true,
        _ => throw const FormatException(),
      };

  var active = '';
  if (tokens.isEmpty || tokens.first.toUpperCase() != 'M') {
    throw const FormatException();
  }
  while (idx < tokens.length && cmds.length < 512) {
    if (!isNum(idx)) {
      active = tokens[idx++];
      if (active == 'Z' || active == 'z') {
        recordSegment(cx, cy, sx, sy);
        cmds.add(const SvgClosePath());
        cx = sx;
        cy = sy;
        lastCpx = null;
        lastCpy = null;
        lastCmd = active;
        continue;
      }
    }
    // 残缺指令必须立即失败，尤其是只有一个坐标的 M/L，不能原地循环。
    final count = switch (active.toUpperCase()) {
      'H' || 'V' => 1,
      'M' || 'L' || 'T' => 2,
      'Q' || 'S' => 4,
      'C' => 6,
      'A' => 7,
      _ => throw const FormatException(),
    };
    if (idx + count > tokens.length || !isNum(idx)) {
      throw const FormatException();
    }

    switch (active) {
      case 'M':
      case 'm':
        if (idx + 1 >= tokens.length) break;
        final nx = nextNum() + (active == 'm' ? cx : 0);
        final ny = nextNum() + (active == 'm' ? cy : 0);
        cx = sx = nx;
        cy = sy = ny;
        cmds.add(SvgMoveTo(cx, cy));
        lastCpx = null;
        lastCpy = null;
        lastCmd = active;
        active = active == 'm' ? 'l' : 'L';
      case 'L':
      case 'l':
        if (idx + 1 >= tokens.length) break;
        final nx = nextNum() + (active == 'l' ? cx : 0);
        final ny = nextNum() + (active == 'l' ? cy : 0);
        recordSegment(cx, cy, nx, ny);
        cx = nx;
        cy = ny;
        cmds.add(SvgLineTo(cx, cy));
        lastCpx = null;
        lastCpy = null;
        lastCmd = active;
      case 'H':
      case 'h':
        final nx = nextNum() + (active == 'h' ? cx : 0);
        recordSegment(cx, cy, nx, cy);
        cx = nx;
        cmds.add(SvgLineTo(cx, cy));
        lastCpx = null;
        lastCpy = null;
        lastCmd = active;
      case 'V':
      case 'v':
        final ny = nextNum() + (active == 'v' ? cy : 0);
        recordSegment(cx, cy, cx, ny);
        cy = ny;
        cmds.add(SvgLineTo(cx, cy));
        lastCpx = null;
        lastCpy = null;
        lastCmd = active;
      case 'C':
      case 'c':
        if (idx + 5 >= tokens.length) {
          idx = tokens.length;
          break;
        }
        final rel = active == 'c';
        final x1 = nextNum() + (rel ? cx : 0);
        final y1 = nextNum() + (rel ? cy : 0);
        final x2 = nextNum() + (rel ? cx : 0);
        final y2 = nextNum() + (rel ? cy : 0);
        final nx = nextNum() + (rel ? cx : 0);
        final ny = nextNum() + (rel ? cy : 0);
        if (firstStart == null) recordSegment(cx, cy, x1, y1);
        recordSegment(x2, y2, nx, ny);
        cmds.add(SvgCubicTo(x1, y1, x2, y2, nx, ny));
        lastCpx = x2;
        lastCpy = y2;
        cx = nx;
        cy = ny;
        lastCmd = active;
      case 'S':
      case 's':
        if (idx + 3 >= tokens.length) {
          idx = tokens.length;
          break;
        }
        final rel = active == 's';
        final hasPrev = const {'C', 'c', 'S', 's'}.contains(lastCmd);
        final x1 = hasPrev && lastCpx != null ? 2 * cx - lastCpx : cx;
        final y1 = hasPrev && lastCpy != null ? 2 * cy - lastCpy : cy;
        final x2 = nextNum() + (rel ? cx : 0);
        final y2 = nextNum() + (rel ? cy : 0);
        final nx = nextNum() + (rel ? cx : 0);
        final ny = nextNum() + (rel ? cy : 0);
        if (firstStart == null) recordSegment(cx, cy, x1, y1);
        recordSegment(x2, y2, nx, ny);
        cmds.add(SvgCubicTo(x1, y1, x2, y2, nx, ny));
        lastCpx = x2;
        lastCpy = y2;
        cx = nx;
        cy = ny;
        lastCmd = active;
      case 'Q':
      case 'q':
        if (idx + 3 >= tokens.length) {
          idx = tokens.length;
          break;
        }
        final rel = active == 'q';
        final x1 = nextNum() + (rel ? cx : 0);
        final y1 = nextNum() + (rel ? cy : 0);
        final nx = nextNum() + (rel ? cx : 0);
        final ny = nextNum() + (rel ? cy : 0);
        if (firstStart == null) recordSegment(cx, cy, x1, y1);
        recordSegment(x1, y1, nx, ny);
        cmds.add(SvgQuadTo(x1, y1, nx, ny));
        lastCpx = x1;
        lastCpy = y1;
        cx = nx;
        cy = ny;
        lastCmd = active;
      case 'T':
      case 't':
        if (idx + 1 >= tokens.length) {
          idx = tokens.length;
          break;
        }
        final rel = active == 't';
        final hasPrev = const {'Q', 'q', 'T', 't'}.contains(lastCmd);
        final x1 = hasPrev && lastCpx != null ? 2 * cx - lastCpx : cx;
        final y1 = hasPrev && lastCpy != null ? 2 * cy - lastCpy : cy;
        final nx = nextNum() + (rel ? cx : 0);
        final ny = nextNum() + (rel ? cy : 0);
        if (firstStart == null) recordSegment(cx, cy, x1, y1);
        recordSegment(x1, y1, nx, ny);
        cmds.add(SvgQuadTo(x1, y1, nx, ny));
        lastCpx = x1;
        lastCpy = y1;
        cx = nx;
        cy = ny;
        lastCmd = active;
      case 'A':
      case 'a':
        if (idx + 6 >= tokens.length) {
          idx = tokens.length;
          break;
        }
        final rel = active == 'a';
        final rx = nextNum().abs();
        final ry = nextNum().abs();
        final rot = nextNum();
        final large = nextFlag();
        final sweep = nextFlag();
        final nx = nextNum() + (rel ? cx : 0);
        final ny = nextNum() + (rel ? cy : 0);
        recordSegment(cx, cy, nx, ny);
        cmds.add(SvgArcTo(rx, ry, rot, large, sweep, nx, ny));
        cx = nx;
        cy = ny;
        lastCpx = null;
        lastCpy = null;
        lastCmd = active;
      default:
        idx = tokens.length;
    }
  }

  if (idx != tokens.length) throw const FormatException();
  return ParsedSvgPath(
    commands: cmds,
    startPoint: firstStart,
    startAngle: firstAngle,
    endPoint: lastEnd,
    endAngle: lastAngle,
  );
}
