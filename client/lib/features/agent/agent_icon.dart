import 'package:flutter/material.dart';

/// 助手页的线条图标，24 网格，路径与咕嘎 AI 一致。
enum AgentIcons {
  menu(['M4 8h16M4 16h10']),
  copy([
    'M9 6V5a2 2 0 0 1 2-2h8a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2h-1',
    'M5 8h8a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-9a2 2 0 0 1 2-2z',
  ]),
  edit([
    'M12 4H6a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-6',
    'M17.5 3.5a2.1 2.1 0 0 1 3 3L12 15l-4 1 1-4z',
  ]),
  pencil(['M4 16 16 4a2.8 2.8 0 0 1 4 4L8 20l-5 1z', 'M14 6l4 4']),
  temporary([
    'M3.5 11h17M6.5 11l1.2-5.2a1.6 1.6 0 0 1 2.2-1.1l1.3.5a2.4 2.4 0 0 0 1.6 0l1.3-.5a1.6 1.6 0 0 1 2.2 1.1L17.5 11',
    'M4.3 16.5a3 3 0 1 0 6 0a3 3 0 1 0-6 0M13.7 16.5a3 3 0 1 0 6 0a3 3 0 1 0-6 0M10.3 16.2a2.6 2.6 0 0 1 3.4 0',
  ]),
  retry(['M21 12a9 9 0 1 1-9-9c2.52 0 4.93 1 6.74 2.74L21 8', 'M21 3v5h-5']),
  image([
    'M6 3h12a3 3 0 0 1 3 3v12a3 3 0 0 1-3 3H6a3 3 0 0 1-3-3V6a3 3 0 0 1 3-3z',
    'M11 9a2 2 0 1 1-4 0a2 2 0 1 1 4 0z',
    'm21 15-5-5L5 21',
  ]),
  clock(['M21 12a9 9 0 1 1-18 0a9 9 0 1 1 18 0z', 'M12 7v5l3 2']),
  book([
    'M2 5h6a4 4 0 0 1 4 4v11a3 3 0 0 0-3-3H2z',
    'M22 5h-6a4 4 0 0 0-4 4v11a3 3 0 0 1 3-3h7z',
  ]),
  calendar([
    'M6 5h12a2.5 2.5 0 0 1 2.5 2.5v10a2.5 2.5 0 0 1 -2.5 2.5H6a2.5 2.5 0 0 1 -2.5 -2.5v-10A2.5 2.5 0 0 1 6 5z',
    'M8 3v4M16 3v4M3.5 10h17',
  ]),
  exam([
    'M9 5H7a2 2 0 0 0 -2 2v12a2 2 0 0 0 2 2h10a2 2 0 0 0 2 -2V7a2 2 0 0 0 -2 -2h-2',
    'M10 3h4a1 1 0 0 1 1 1v2a1 1 0 0 1 -1 1h-4a1 1 0 0 1 -1 -1V4a1 1 0 0 1 1 -1z',
    'M9 12h6M9 16h4',
  ]),
  chart(['M5 19V12M12 19V5M19 19V9M3 19h18']),
  plus(['M12 5v14M5 12h14']),
  up(['M12 19V5M6 11l6-6 6 6']),
  search(['M18 11a7 7 0 1 1-14 0a7 7 0 1 1 14 0z', 'm20 20-4-4']),
  server([
    'M5 4h14a2 2 0 0 1 2 2v3a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2z',
    'M5 13h14a2 2 0 0 1 2 2v3a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-3a2 2 0 0 1 2-2z',
  ]),
  back(['M15 5l-7 7 7 7']),
  more([]),
  right(['M10 7l5 5-5 5']),
  down(['M7 10l5 5 5-5']),
  collapse(['M7 14l5-5 5 5']),
  star(['M12 3.5v17M4.6 7.75l14.8 8.5M19.4 7.75l-14.8 8.5']),
  done([
    'M20.5 12a8.5 8.5 0 1 1-17 0a8.5 8.5 0 1 1 17 0z',
    'M8.5 12.2l2.5 2.5 4.5-5'
  ]),
  alert([
    'M20.5 12a8.5 8.5 0 1 1-17 0a8.5 8.5 0 1 1 17 0z',
    'M12 7.8v5M12 16v.1'
  ]),
  bell(['M6 16V11a6 6 0 0 1 12 0v5l1.5 2h-15z', 'M10 21h4']),
  trophy([
    'M7 4h10v5a5 5 0 0 1-10 0z',
    'M7 6H4c0 3 1 4.5 3.5 4.5M17 6h3c0 3-1 4.5-3.5 4.5M12 14v4M8.5 20.5h7'
  ]),
  bookmark(['M6.5 4h11v16l-5.5-4-5.5 4z']),
  lock([
    'M7.5 11h9a2.5 2.5 0 0 1 2.5 2.5v4a2.5 2.5 0 0 1-2.5 2.5h-9A2.5 2.5 0 0 1 5 17.5v-4A2.5 2.5 0 0 1 7.5 11z',
    'M8 11V8a4 4 0 0 1 8 0v3'
  ]),
  pin(['M9 4h6l-1 6 3 3H7l3-3z', 'M12 13v7']),
  trash(['M5 7h14M10 4h4M7 7l1 13h8l1-13']),
  camera([
    'M6 7h3l1.5-3h3L15 7h3a3 3 0 0 1 3 3v7a3 3 0 0 1-3 3H6a3 3 0 0 1-3-3v-7a3 3 0 0 1 3-3z',
    'M15.5 13.5a3.5 3.5 0 1 1-7 0a3.5 3.5 0 1 1 7 0z'
  ]),
  file(['M7 3h7l4 4v14H7z', 'M14 3v4h4']);

  const AgentIcons(this.paths);
  final List<String> paths;
}

class AgentIcon extends StatelessWidget {
  const AgentIcon(this.icon, {super.key, this.size = 21, this.color});
  final AgentIcons icon;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
      dimension: size,
      child: CustomPaint(
          painter: _IconPainter(icon, color ?? IconTheme.of(context).color!)));
}

class _IconPainter extends CustomPainter {
  _IconPainter(this.icon, this.color);
  final AgentIcons icon;
  final Color color;
  static final _cache = <String, Path>{};

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    if (icon == AgentIcons.more) {
      for (final x in [5.0, 12.0, 19.0]) {
        canvas.drawCircle(Offset(x, 12), 1.4, Paint()..color = color);
      }
      return;
    }
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final d in icon.paths) {
      canvas.drawPath(_cache.putIfAbsent(d, () => _svgPath(d)), stroke);
    }
  }

  @override
  bool shouldRepaint(_IconPainter old) =>
      old.icon != icon || old.color != color;
}

/// 够画图标用的 SVG path 解析：M L H V C S Q A Z（大小写都支持）。
Path _svgPath(String d) {
  final path = Path();
  final tokens = RegExp(
    r'[MmLlHhVvCcSsQqAaZz]|-?(?:\d+\.?\d*|\.\d+)',
  ).allMatches(d).map((m) => m.group(0)!).toList();
  var i = 0, cmd = 'M';
  var x = 0.0, y = 0.0, sx = 0.0, sy = 0.0, cx = 0.0, cy = 0.0;
  bool isCmd(String t) => RegExp(r'^[A-Za-z]$').hasMatch(t);
  double n() => double.parse(tokens[i++]);
  while (i < tokens.length) {
    if (isCmd(tokens[i])) cmd = tokens[i++];
    final rel = cmd == cmd.toLowerCase();
    final ox = rel ? x : 0.0, oy = rel ? y : 0.0;
    switch (cmd.toUpperCase()) {
      case 'M':
        x = ox + n();
        y = oy + n();
        path.moveTo(x, y);
        sx = x;
        sy = y;
        cmd = rel ? 'l' : 'L';
      case 'L':
        x = ox + n();
        y = oy + n();
        path.lineTo(x, y);
      case 'H':
        x = ox + n();
        path.lineTo(x, y);
      case 'V':
        y = oy + n();
        path.lineTo(x, y);
      case 'C':
        final x1 = ox + n(), y1 = oy + n();
        cx = ox + n();
        cy = oy + n();
        x = ox + n();
        y = oy + n();
        path.cubicTo(x1, y1, cx, cy, x, y);
      case 'S':
        final x1 = 2 * x - cx, y1 = 2 * y - cy;
        cx = ox + n();
        cy = oy + n();
        x = ox + n();
        y = oy + n();
        path.cubicTo(x1, y1, cx, cy, x, y);
      case 'Q':
        final x1 = ox + n(), y1 = oy + n();
        x = ox + n();
        y = oy + n();
        path.quadraticBezierTo(x1, y1, x, y);
      case 'A':
        final rx = n(), ry = n(), rot = n(), large = n() != 0;
        final sweep = n() != 0;
        x = ox + n();
        y = oy + n();
        path.arcToPoint(
          Offset(x, y),
          radius: Radius.elliptical(rx, ry),
          rotation: rot,
          largeArc: large,
          clockwise: sweep,
        );
      case 'Z':
        path.close();
        x = sx;
        y = sy;
    }
    if (cmd.toUpperCase() != 'C' && cmd.toUpperCase() != 'S') {
      cx = x;
      cy = y;
    }
  }
  return path;
}
