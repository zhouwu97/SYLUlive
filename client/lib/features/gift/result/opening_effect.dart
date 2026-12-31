part of 'gift_result_view.dart';

class _OpeningEffect extends StatelessWidget {
  const _OpeningEffect(
      {required this.ms,
      required this.timing,
      required this.springFestival,
      required this.own});
  final double ms;
  final GiftResultTiming timing;
  final bool springFestival;
  final Uint8List? own;

  @override
  Widget build(BuildContext context) {
    final kind = timing.result.animation;
    if (ms < 420 || kind == 'off') return const SizedBox.shrink();
    final t = ms - 420;
    final opacity = 1 - timing.quiet(ms);
    if (kind == 'own') {
      if (own == null) return const SizedBox.shrink();
      return Opacity(
          opacity: opacity * easeOut(_u(t, 0, 300)),
          child: Image.memory(own!,
              excludeFromSemantics: true,
              cacheWidth: 780,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox.shrink()));
    }
    return CustomPaint(painter: _Celebration(kind, t, springFestival, opacity));
  }
}

class _Celebration extends CustomPainter {
  const _Celebration(this.kind, this.ms, this.springFestival, this.opacity);
  final String kind;
  final bool springFestival;
  final double ms, opacity;

  static const _blue = [
    Color(0xff8fb4ff),
    Color(0xffffd9a0),
    Color(0xffffffff),
    Color(0xffff9d8a)
  ];
  static const _red = [
    Color(0xffffcf7d),
    Color(0xffff9076),
    Color(0xfffff1d0),
    Color(0xffffb35c)
  ];
  List<Color> get colors => springFestival ? _red : _blue;

  @override
  void paint(Canvas c, Size size) {
    switch (kind) {
      case 'paper':
        _paper(c);
      case 'lantern':
        _lanterns(c);
      case 'fire':
        _shell(c, ms, const Offset(195, 430), const Offset(148, 134), 476, 108,
            234, colors.first);
        _shell(c, ms - 164, const Offset(240, 420), const Offset(272, 168), 428,
            65, 162, colors[1]);
    }
  }

  void _paper(Canvas c) {
    final random = math.Random(399).nextDouble;
    final paint = Paint();
    for (int i = 0; i < 45; i++) {
      final a = (i.isOdd ? -1.24 : -1.9) + (random() - .5) * .62;
      final v = 620 + random() * 760, t = ms / 1000 - random() * .22;
      final w = 5 + random() * 5, h = i % 5 == 0 ? 26 + random() * 16 : w * 1.5;
      final speed = 5 + random() * 7,
          phase = random() * 6,
          rotation = random() * 6 + (random() - .5) * 5 * t;
      if (t < 0) continue;
      final d = (1 - math.exp(-1.75 * t)) / 1.75;
      final x = (i.isOdd ? 6 : 384) +
          math.cos(a) * v * d +
          (math.cos(phase) - math.cos(t * 3 + phase)) * 26 / 3;
      final y = 560 + math.sin(a) * v * d + 330 / 1.75 * (t - d);
      final fold = math.cos(t * speed + phase);
      c.save();
      c.translate(x, y);
      c.rotate(rotation);
      final color = colors[i % 4];
      paint.color = color.withValues(alpha: opacity);
      if (h > 20) {
        final path = Path();
        for (int j = 0; j <= 14; j++) {
          final x = math.sin(j * .8 + t * 7) * 5 * fold,
              y = (j / 14 - .5) * h * 1.5;
          if (j == 0) {
            path.moveTo(x, y);
          } else {
            path.lineTo(x, y);
          }
        }
        c.drawPath(
            path,
            paint
              ..style = PaintingStyle.stroke
              ..strokeWidth = 3.2);
      } else {
        c.scale(1, fold.abs() * .92 + .08);
        if (fold < 0) {
          paint.color = Color.alphaBlend(const Color(0x400a1230), color)
              .withValues(alpha: opacity);
        }
        c.drawRect(Rect.fromLTWH(-w / 2, -h / 2, w, h),
            paint..style = PaintingStyle.fill);
      }
      c.restore();
    }
  }

  void _lanterns(Canvas c) {
    final random = math.Random(44).nextDouble;
    final paint = Paint();
    final shape = Path()
      ..moveTo(55, 146)
      ..cubicTo(38, 104, 34, 50, 60, 38)
      ..quadraticBezierTo(80, 30, 100, 38)
      ..cubicTo(126, 50, 122, 104, 105, 146)
      ..close();
    for (int i = 0; i < 7; i++) {
      final z = .17 + .4 * i * i / 49, phase = random() * 6;
      final t = ms / 1000 - random() * .24, sw = math.sin(t * .9 + phase);
      final x = 20 + ((i * .618 + .13) % 1) * 350 + sw * 13 * z;
      final y = 207 +
          random() * 221 -
          (115 + 125 * z) * (t + .25 * (1 - math.exp(-t)));
      if (t < 0 || y < -40) continue;
      final a = opacity *
          _u(t, 0, .6) *
          _u(y, -40, 130) *
          (.5 + .5 * z) *
          (.93 + .07 * math.sin(t * 11 + phase));
      c.save();
      c.translate(x, y);
      c.rotate(sw * .05);
      c.scale(z);
      c.translate(-80, -100);
      paint
        ..color = Colors.white
        ..style = PaintingStyle.fill
        ..shader = ui.Gradient.radial(const Offset(80, 106), 80, [
          const Color(0xffffb45a).withValues(alpha: a * .53),
          const Color(0x00ff9a3c)
        ]);
      c.drawRect(const Rect.fromLTWH(0, 0, 160, 200), paint);
      paint.shader =
          ui.Gradient.linear(const Offset(0, 34), const Offset(0, 146), [
        const Color(0xffd9572b).withValues(alpha: a),
        const Color(0xfff98f3e).withValues(alpha: a),
        const Color(0xffffe6a0).withValues(alpha: a)
      ], const [
        0,
        .5,
        1
      ]);
      c.drawPath(shape, paint);
      paint
        ..shader = null
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = const Color(0xff8f2f14).withValues(alpha: a * .33);
      for (final s in [-15.0, 15.0]) {
        c.drawPath(
            Path()
              ..moveTo(80 + s * .6, 34)
              ..quadraticBezierTo(80 + s * 2.1, 90, 80 + s * .95, 146),
            paint);
      }
      c.save();
      c.clipPath(shape);
      c.drawRect(
          const Rect.fromLTWH(30, 90, 100, 60),
          Paint()
            ..shader = ui.Gradient.radial(const Offset(80, 136), 40, [
              const Color(0xfffffbe6).withValues(alpha: a),
              const Color(0x00ffdf8a)
            ]));
      c.restore();
      paint
        ..color = const Color(0xff6d2a14).withValues(alpha: a)
        ..strokeWidth = 3;
      c.drawOval(const Rect.fromLTWH(55, 141.5, 50, 9), paint);
      c.restore();
    }
  }

  void _shell(Canvas c, double age, Offset start, Offset end, double duration,
      int count, double speed, Color color) {
    if (age <= 0) return;
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..blendMode = BlendMode.plus;
    if (age < duration) {
      Offset point(double u) =>
          Offset.lerp(start, end, 1 - math.pow(1 - u, 2.2).toDouble())! +
          Offset(math.sin(u * 9) * 1.6 * (1 - u), 0);
      final u = age / duration;
      for (int i = 0; i < 12; i++) {
        paint
          ..strokeWidth = 1.7 * (1 - i / 20)
          ..color = const Color(0xfffff2d6)
              .withValues(alpha: opacity * .85 * (1 - u * .7) * (1 - i / 12));
        c.drawLine(point(_u(age - i * 16, 0, duration)),
            point(_u(age - (i + 1) * 16, 0, duration)), paint);
      }
      return;
    }
    final random = math.Random(count).nextDouble;
    for (int i = 0; i < count; i++) {
      final z = 1 - 2 * (i + .5) / count, a = i * 2.39996 + random() * .045;
      final core = i % 5 == 0;
      final v = speed * (core ? .35 + random() * .2 : .84 + random() * .31);
      final t = (age - duration) / 1000 - random() * .036;
      final u = t / (1.62 * (.72 + random() * .36) * (core ? .61 : 1));
      final tint = core || random() < .12 ? const Color(0xffffe6a9) : color;
      final phase = random() * 17,
          w = 1.84 * (.55 + random() * .61),
          drag = 1.98 + random() * .26;
      if (u <= 0 || u >= 1) continue;
      final along = math.min(t * .88, .09 + w * .14);
      final vx = math.cos(a) * v * math.sqrt(1 - z * z), vy = z * v - 94 / drag;
      Offset point(double t) {
        final d = (1 - math.exp(-t * drag)) / drag;
        return end + Offset(vx * d, vy * d + t * 94 / drag);
      }

      final shine = .5 + .5 * math.sin(t * 24 + phase);
      final light = opacity *
          (1 - math.pow(u, 1.72)) *
          (.65 + .35 * shine) *
          (.48 + .52 * _soft(t, 0, .16));
      final head = point(t);
      Offset last = head;
      for (int j = 1; j <= 4; j++) {
        final next = point(t - along * j * .25);
        paint
          ..color = tint.withValues(alpha: light * (1 - j * .214))
          ..strokeWidth = w * (1 - j * .155);
        c.drawLine(last, next, paint);
        if (w > 1.48) {
          paint.color =
              const Color(0xffffefca).withValues(alpha: light * (1 - j * .214));
          c.drawCircle(
              next +
                  Offset(math.sin(phase * 6 + j * 4) * 1.8,
                      math.cos(phase - j * 6) * 1.8),
              .59,
              paint);
        }
        last = next;
      }
      final radius = (.74 + shine * .68) * (1 - u * .36) * w;
      c.drawCircle(
          head,
          radius,
          paint
            ..color = const Color(0xffffedd5).withValues(alpha: light * .27));
      c.drawCircle(head, radius * .42,
          paint..color = Colors.white.withValues(alpha: light));
    }
  }

  @override
  bool shouldRepaint(_Celebration old) =>
      old.ms != ms || old.kind != kind || old.springFestival != springFestival;
}
