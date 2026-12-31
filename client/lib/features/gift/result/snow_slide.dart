part of 'gift_result_view.dart';

const _incline = 22 * math.pi / 180;
const _banks = [(87.0, 41.0, 8.0), (200.0, 51.0, 12.0)];

double _contour(double d) {
  double y = 0;
  for (final (mid, width, height) in _banks) {
    final u = (d - mid) / width;
    if (u.abs() < 1) y -= height * (1 + math.cos(math.pi * u)) / 2;
  }
  return y;
}

class _LogPose {
  _LogPose(double t) {
    final u = ((t - 1030) / 1000).clamp(0.0, 2.35);
    // 实际坡长为 120θ。按变焦后的半径 ds/dθ = 32 + 0.15s 积分求屏幕弧长。
    angle = 2.48 * u + .69 * u * u;
    final s = 32 * (math.exp(.15 * angle) - 1) / .15;
    radius = 32 + .15 * s;
    int lo = 0, hi = _arc.length - 1;
    while (hi - lo > 1) {
      final mid = (lo + hi) ~/ 2;
      if (_arc[mid] < s) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    d = lo + (s - _arc[lo]) / (_arc[hi] - _arc[lo]);
    for (final (mid, _, h) in _banks) {
      final v = d - mid;
      if (v > 0 && v < 44) lift = 4 * h * .64 * (v / 44) * (1 - v / 44);
      if (v >= 44 && v < 63) press = math.sin(math.pi * (v - 44) / 19);
    }
  }
  late final double angle, d, radius;
  double lift = 0, press = 0;
  static final _arc = () {
    final list = [0.0];
    for (double j = 1; j <= 720; j++) {
      final dy = _contour(j) - _contour(j - 1);
      list.add(list.last + math.sqrt(1 + dy * dy));
    }
    return list;
  }();
}

class _SnowSlide {
  _SnowSlide(this.t, this.compact) : pose = _LogPose(t);
  final double t;
  final bool compact;
  final _LogPose pose;
  double get age => t - 2740;
  double get ref => compact ? 364 : 443;
  double get camera => _soft(t, 782, 1207) * (1 - _soft(t, 3285, 3740));
  double get base =>
      ref + ((compact ? 693 : 844) + 120 - ref) * math.pow(1 - camera, 1.65);
  double get shake => age < 0
      ? pose.press * 1.2
      : age < 570
          ? math.sin(age * .075) * 5 * math.exp(-age / 153)
          : 0;

  Widget transformReceipt(Widget child, double top) {
    final sink = _soft(pose.d, 210, 323), rise = _soft(age, 493, 873);
    final focus = _soft(t, 782, 1207) * (1 - rise);
    final z = 1 - .445 * focus, squash = 1 - .96 * sink * (1 - rise);
    final s = math.max(0, age - 873) / 1000;
    final bounce = 39 * math.exp(-11 * s) * math.sin(27 * s);
    return Transform(
      alignment: Alignment.bottomCenter,
      transform: Matrix4.identity()
        ..translateByDouble(
            -55 * focus,
            (ref + 24 - top - 204) * focus - bounce + sink * (1 - rise) * 14,
            0,
            1)
        ..rotateZ(-_incline * focus + .003 * bounce)
        ..scaleByDouble(z, z * squash, 1, 1),
      child: Opacity(opacity: 1 - _soft(1 - squash, .62, .92), child: child),
    );
  }
}

// 在断面和筒身的切向上补齐两帧之间的转角。网格只携带纹理坐标，图集始终只解码一份。
class _WoodMesh {
  static const cols = 29, rows = 26;
  static const bottoms = [
    281,
    282,
    282,
    283,
    283,
    283,
    281,
    284,
    285,
    283,
    283,
    284,
    286,
    285,
    286,
    285,
    285,
    286,
    287,
    285,
    282,
    282,
    284,
    284,
    285,
    285,
    284,
    284,
    284,
    282,
    282,
    281
  ];
  final indices = Uint16List((rows - 1) * (cols - 1) * 6);
  final velocity = Float32List(rows * cols * 2);
  final positions = Float32List(rows * cols * 2);
  final uv = Float32List(rows * cols * 2);
  final origin = Float32List(rows * cols * 2);

  _WoodMesh() {
    int j = 0;
    for (int row = 0; row < rows; row++) {
      for (int col = 0; col < cols; col++) {
        final index = row * cols + col;
        if (row > 0 && col > 0) {
          final top = index - cols;
          indices[j++] = top - 1;
          indices[j++] = top;
          indices[j++] = index;
          indices[j++] = index;
          indices[j++] = index - 1;
          indices[j++] = top - 1;
        }
        final x = col * 12.0, y = row * 12.0;
        double a = (216 - x) / .883, b = (166.5 - y + a * .0815) / .985;
        if (a > 0 && a * a + b * b > 120 * 120) {
          final v = b - .377 * a;
          final depth = ((a +
                      .377 * b -
                      math.sqrt(math.max(0, 120 * 120 * 1.142 - v * v))) /
                  1.142)
              .clamp(0.0, 96.0);
          a -= depth;
          b -= depth * .377;
        }
        int i = 2 * index;
        origin[i] = x;
        origin[i + 1] = y;
        velocity[i] = -.883 * b;
        velocity[i + 1] = a * .985 + .0815 * b;
      }
    }
  }

  void paint(Canvas c, ui.Image atlas, double angle) {
    final tick = angle * 16 / math.pi;
    final cell = tick.round() % 32;
    final delta = (tick - tick.round()) * math.pi / 16;
    final sx = cell % 8 * 448 + 56, sy = cell ~/ 8 * 416 + 58;
    for (int i = 0; i < origin.length; i += 2) {
      positions[i] = origin[i] + delta * velocity[i];
      positions[i + 1] = origin[i + 1] + delta * velocity[i + 1];
      uv[i] = sx + origin[i];
      uv[i + 1] = sy + origin[i + 1];
    }
    final lower = tick.floor() % 32;
    final y =
        ui.lerpDouble(bottoms[lower], bottoms[(lower + 1) % 32], tick % 1)!;
    c.translate(-210, -y);
    final mesh = ui.Vertices.raw(ui.VertexMode.triangles, positions,
        indices: indices, textureCoordinates: uv);
    final shader = ui.ImageShader(
        atlas, TileMode.clamp, TileMode.clamp, Matrix4.identity().storage,
        filterQuality: FilterQuality.low);
    c.drawVertices(
        mesh,
        BlendMode.srcOver,
        Paint()
          ..shader = shader
          ..colorFilter =
              const ColorFilter.mode(Color(0x244463a9), BlendMode.srcATop));
    mesh.dispose();
    shader.dispose();
  }
}

class _RollingWood extends CustomPainter {
  _RollingWood(this.slide, this.log);
  final _SnowSlide slide;
  final ui.Image? log;
  static final _mesh = _WoodMesh();
  static final _rand = math.Random(712).nextDouble;
  static final _dust = List.generate(
      192,
      (_) => (
            delay: _rand(),
            vx: _rand() - .45,
            vy: _rand(),
            r: .56 + math.pow(_rand(), 3) * 2.65,
            phase: _rand() * 7
          ));
  static final _flakes = List.generate(
      64,
      (_) => (
            a: _rand() * 6.283,
            z: _rand() * 90,
            r: 1.25 + math.pow(_rand(), 2) * 5.4,
            arrival: 35 + _rand() * 390
          ));

  void _patch(Canvas c, double x, double y, double w, double h, Color color) {
    c.save();
    c.translate(x, y);
    c.scale(w, h);
    final paint = Paint()
      ..shader =
          ui.Gradient.radial(Offset.zero, 1, [color, const Color(0x0080a5ce)]);
    c.drawRect(const Rect.fromLTWH(-1, -1, 2, 2), paint);
    c.restore();
  }

  void _tread(Canvas c, double d) {
    final stop = math.min(585.0, d);
    if (stop < 1) return;
    double edge(double s, int side) =>
        _contour(s) +
        side * (9 + .023 * s) -
        4 +
        .5 * math.sin(s * .57) +
        1.2 * math.sin(s * .19);
    for (final side in [0, 1, -1]) {
      final path = Path()..moveTo(0, edge(0, side == 0 ? 1 : side));
      for (double j = 2; j < stop; j += 2) {
        path.lineTo(-j, edge(j, side == 0 ? 1 : side));
      }
      for (double j = stop; j >= 0; j -= 2) {
        path.lineTo(
            -j,
            side == 0
                ? edge(j, -1)
                : edge(j, side) + side * (3 + math.sin(j * .21) + j * .007));
      }
      c.drawPath(
          path,
          Paint()
            ..color = Color(side == 0
                ? 0x74365782
                : side > 0
                    ? 0x77e9f4ff
                    : 0x48cfe5fe));
    }
    final paint = Paint();
    for (int i = 0; i < _dust.length && i * 2.85 < stop; i++) {
      final j = i * 2.85, p = _dust[i];
      final y = _contour(j) + (p.vy - .5) * (18 + .05 * j) - 4;
      paint.color = Color(p.vx > .1 ? 0x301e3655 : 0x47f4f9ff);
      c.drawRect(Rect.fromLTWH(-j, y, p.r * 1.7, .8 + p.delay * 1.6), paint);
    }
  }

  void _snowOnBark(Canvas c, _LogPose pose) {
    final paint = Paint();
    for (final p in _flakes) {
      final a = p.a - pose.angle, x = math.cos(a), y = math.sin(a);
      if (pose.d < p.arrival || x < .01) continue;
      final u = 216 - p.z - 104 * x, v = 166 - p.z * .37 - 114 * y + 9.7 * x;
      final alpha = math.min(.95, math.min((pose.d - p.arrival) / 36, x * 4));
      for (int j = -3; j <= 3; j++) {
        final grit = math.sin(j * 8 + p.z * 3), w = p.r * (1 - j.abs() * .15);
        paint.color = Color(j % 3 == 0
                ? 0xffbdcfe1
                : y > .1
                    ? 0xffe5edf6
                    : 0xffa3b7ce)
            .withValues(alpha: alpha);
        c.drawOval(
            Rect.fromCenter(
                center: Offset(u + j * w * .96, v + j * w * .23 + grit),
                width: w * 1.84,
                height: w * (.72 + .36 * grit)),
            paint);
      }
    }
  }

  void _spray(Canvas c, _LogPose pose) {
    final d = pose.d, r = pose.radius;
    final front = -d - r * .55,
        force = 1 + math.exp(-math.pow((d - 326) / 48, 2)) + pose.press * .8;
    final base = _contour(d) - pose.lift * .74;
    _patch(
        c, front, base - 2, r * .64, r * .32 * force, const Color(0xace7f6ff));
    _patch(c, front - 7, base - 4, r * .31, r * .12 * force,
        const Color(0xbde1efff));
    final paint = Paint();
    for (int i = 0; i < 76; i++) {
      final p = _dust[i], a = (p.delay + slide.t * .0032) % 1;
      final x = front + r * (p.vx * .79 - a * .36),
          y = base - (1 - a) * a * 4 * p.vy * r * .58 * force;
      final size = p.r * (r / 78) * (.94 - a * .71);
      paint.color = Color(i % 4 != 0 ? 0xfff0f8ff : 0xffb9d5f7)
          .withValues(alpha: 1 - a * a);
      c.drawOval(
          Rect.fromCenter(
              center: Offset(x, y), width: size * 2.56, height: size * 2),
          paint);
    }
  }

  void _burst(
      Canvas c, double age, double x, double y, double amount, double up) {
    if (age < 0 || age > 800) return;
    final paint = Paint();
    for (final p in _dust) {
      final u = age / 1000 - p.delay * .085;
      if (u <= 0 || u > .62) continue;
      final px = x + amount * p.vx * (90 + 426 * u),
          py = y - (up + 270 * p.vy) * u + 630 * u * u;
      paint.color = Color(p.r > 2 ? 0xffeaf6ff : 0xffffffff)
          .withValues(alpha: 1 - u * u / (.62 * .62));
      c.drawOval(
          Rect.fromCenter(
              center: Offset(px, py), width: p.r * 2.9, height: p.r * 2),
          paint);
    }
  }

  @override
  void paint(Canvas c, Size size) {
    final pose = slide.pose, d = pose.d, r = pose.radius;
    if (slide.camera > 0) {
      c.save();
      c.translate(432, slide.base - 237 * math.tan(_incline));
      c.rotate(-_incline);
      _tread(c, d);
      if (d < 356 && slide.camera > .88) {
        _patch(c, -315, 6, 105, 6, const Color(0xa3294061));
        final paint = Paint();
        for (final p in _dust) {
          final x = -322 + p.vx * 163, y = 4 + 4 * p.vy + math.sin(x * .045);
          paint.color = Color(p.r > 2 ? 0xffc9dcf0 : 0xffa2bada);
          c.drawOval(
              Rect.fromCenter(
                  center: Offset(x, y),
                  width: 8 + p.r * 2,
                  height: 2 + 2 * p.r + 2 * p.delay),
              paint);
        }
      }
      if (d < 600 && log != null) {
        _patch(c, -d + 8, _contour(d) + 2, r * 1.38, r * .32,
            const Color(0xd41f365e));
        _patch(
            c, -d + 2, _contour(d), r * .75, r * .16, const Color(0xdc101c32));
        c.save();
        c.translate(-d, _contour(d) - pose.lift);
        c.scale(r / 120 * (1 + pose.press * .021),
            r / 120 * (1 - pose.press * .049));
        _mesh.paint(c, log!, pose.angle);
        _snowOnBark(c, pose);
        c.restore();
        _spray(c, pose);
      }
      c.restore();
    }
    _burst(c, slide.age + 53, 141, slide.ref + 16, 1.1, 148);
    _burst(
        c, slide.age - 640, 166, (slide.compact ? 212 : 298) + 135, 1.26, 172);
  }

  @override
  bool shouldRepaint(_RollingWood old) =>
      old.slide.t != slide.t ||
      old.slide.compact != slide.compact ||
      old.log != log;
}
