part of 'gift_result_view.dart';

// 所有奖品用同一套 480 坐标。720 像素图层在画布上直接裁取，文字实时排版。
class _Prize extends CustomPainter {
  const _Prize(this.result, this.images, this.t);
  final GiftResult result;
  final Map<String, ui.Image> images;
  final double t;
  static const _face = Rect.fromLTWH(0, 0, 480, 480);
  static const _sheet = Rect.fromLTWH(0, 0, 720, 720);

  void _layer(Canvas c, String id,
      {Rect source = _sheet, Rect target = _face, double opacity = 1}) {
    final image = images['${result.kind}-$id'];
    if (image == null || opacity <= 0) return;
    final paint = Paint()
      ..filterQuality = FilterQuality.low
      ..color = Colors.white.withValues(alpha: opacity);
    c.drawImageRect(image, source, target, paint);
  }

  @override
  void paint(Canvas c, Size size) {
    c.save();
    c.scale(size.width / 480);
    final custom = images['custom'];
    if (custom != null) {
      c.drawImageRect(
          custom, _sheet, _face, Paint()..filterQuality = FilterQuality.low);
    } else {
      switch (result.kind) {
        case 'bili':
          _member(c);
        case 'card':
          _calendar(c);
        case 'exp':
          _experience(c);
        case 'secret':
          _slice(c);
      }
    }
    c.restore();
  }

  double phase(double a, double b) => _u(t, a, b);
  double step(double a, double b) => _soft(t, a, b);

  void _label(Canvas c, String text, Rect box, double size, Color color,
      {bool left = false}) {
    final painter = TextPainter(
        textDirection: TextDirection.ltr,
        maxLines: 1,
        text: TextSpan(
            text: text,
            style: TextStyle(
              fontFamily: 'NotoSansCJKsc',
              fontSize: size,
              fontWeight: FontWeight.bold,
              color: color,
              shadows: left
                  ? const [
                      Shadow(
                          color: Color(0x8cb3245c),
                          offset: Offset(0, .7),
                          blurRadius: 1.3)
                    ]
                  : null,
            )))
      ..layout();
    final z = math.min(1.0, box.width / painter.width);
    c.save();
    c.translate(
        left ? box.left : box.center.dx - painter.width * z / 2, box.center.dy);
    c.scale(z, 1);
    painter.paint(c, Offset(0, -painter.height / 2));
    painter.dispose();
    c.restore();
  }

  void _member(Canvas c) {
    final drop = phase(0, .24), land = math.sin(phase(.24, .34) * math.pi);
    c.translate(240, 240 - 75 * (1 - drop * drop) + land * 4);
    c.scale(1 + .016 * land, 1 - .039 * land);
    c.translate(-240, -240);
    _layer(c, 'base');
    c.save();
    const window = Rect.fromLTWH(52, 131, 376, 216);
    c.clipRRect(RRect.fromRectAndRadius(window, const Radius.circular(13)));
    final shift = 16 - 20 * step(.36, .67) + 4 * step(.77, .96);
    c.save();
    c.translate(0, shift);
    _layer(c, 'face');
    _label(c, result.name == 'B站大会员' ? '大会员' : result.name,
        const Rect.fromLTWH(98, 142, 146, 30), 23, Colors.white,
        left: true);
    c.restore();
    c.save();
    c.translate(234, 259 + shift);
    final clink = step(.57, .735), recoil = step(.741, .823) - step(.844, 1);
    for (final s in [-1.0, 1.0]) {
      c.save();
      c.translate(s * (59 + 20 * (1 - clink) + recoil * 8),
          4 * (1 - clink) + recoil * 3);
      c.rotate(s * ((1 - clink) * .235 + recoil * .105 - clink * .027));
      _layer(c, 'glasses',
          source: Rect.fromLTWH(s < 0 ? 0 : 360, 0, 360, 720),
          target: Rect.fromLTWH(-120 + 30 * s, -240, 240, 480));
      c.restore();
    }
    final splash = phase(.73, .963);
    if (splash > 0) {
      c.scale(1.16);
      for (int i = 0; i < 5; i++) {
        final a = (i - 2) * .42, d = 13 + (i.isEven ? 22 : 15) * splash;
        c.save();
        c.translate(
            math.sin(a) * d,
            -53 -
                math.cos(a) * d -
                53 * splash * (1 - splash) +
                5 * splash * splash);
        c.rotate(a);
        c.scale(math.min(1, splash * 3));
        final bubble = Rect.fromCenter(
            center: Offset.zero,
            width: i == 2 ? 9.4 : 6.2,
            height: 10.0 + 2 * (i % 3));
        c.drawOval(bubble, Paint()..color = const Color(0xffff9824));
        c.drawOval(
            bubble,
            Paint()
              ..color = const Color(0xfffff6bc)
              ..strokeWidth = 2
              ..style = PaintingStyle.stroke);
        c.restore();
      }
    }
    c.restore();
    final gleam = phase(.34, .7);
    if (gleam > 0 && gleam < 1) {
      final x = -140 + gleam * 660;
      c.drawRect(
          window,
          Paint()
            ..shader = ui.Gradient.linear(
                Offset(x, 244), Offset(x + 155, 297), const [
              Color(0x00ffffff),
              Color(0x44ffffff),
              Color(0x16ffffff),
              Color(0x00ffffff)
            ], const [
              0,
              .42,
              .64,
              1
            ]));
    }
    c.restore();
    final pull = step(.15, .4),
        knot = step(.2, .43) + .1 * math.sin(phase(.32, .515) * math.pi);
    final opacity = math.min(1.0, pull * 3);
    c.save();
    c.clipRect(const Rect.fromLTWH(16, 218, 220, 168));
    c.translate(-24 * (1 - pull), 0);
    _layer(c, 'silk', opacity: opacity);
    c.restore();
    c.save();
    c.translate(393, 145);
    c.rotate(-.42 * (1 - knot));
    c.scale(1.06 - .06 * knot, .12 + .88 * knot);
    c.translate(-393, -145);
    _layer(c, 'silk',
        source: const Rect.fromLTWH(360, 0, 360, 450),
        target: const Rect.fromLTWH(240, 0, 240, 300),
        opacity: opacity);
    c.restore();
    final a = phase(.32, .995);
    c.translate(393, 145);
    c.rotate((1 - a) * math.cos(4 * math.pi * a) * .202);
    c.scale(step(.3, .434));
    c.translate(-393, -145);
    _layer(c, 'tag');
  }

  void _calendar(Canvas c) {
    final u = phase(0, .218);
    c.translate(238, 395 - 69 * (1 - u * u));
    c.rotate(-.028 - .054 * (1 - u));
    final press = .024 * math.sin(phase(.218, .315) * math.pi);
    c.scale(.90 + .10 * u + press * .6, .84 + .16 * u - press);
    c.translate(-238, -395);
    _layer(c, 'base', opacity: phase(0, .085));
    final lit = phase(.206, .545) * 27;
    for (int i = 0; i < lit.ceil(); i++) {
      final x = 80.0 + (i % 7) * 49, y = 219.0 + i ~/ 7 * 45;
      _layer(c, 'dots',
          source: Rect.fromLTWH((x - 18) * 1.5, (y - 18) * 1.5, 54, 54),
          target: Rect.fromLTWH(x - 18, y - 18, 36, 36),
          opacity: math.min(1, lit - i));
    }
    final a = phase(.556, .70);
    if (a > 0) {
      c.save();
      final squash = .08 * math.sin(phase(.70, .786) * math.pi);
      c.translate(392 + 13 * (1 - a), 370 - 120 * (1 - a * a));
      c.scale(1 + (1 - a) * .19 + squash * .5, 1 + (1 - a) * .19 - squash);
      c.rotate((a - 1) * .21);
      _layer(c, 'patch',
          target: const Rect.fromLTWH(-392, -370, 480, 480),
          opacity: math.min(1, a * 3));
      final tick = phase(.72, .855);
      if (tick > 0) {
        final u = math.min(1.0, tick * 3);
        final mark = Path()
          ..moveTo(-28, 1)
          ..lineTo(-28 + 19 * u, 1 + 18 * u);
        if (tick > 1 / 3) {
          mark.lineTo(-9 + 39 * (tick * 1.5 - .5), 19 - 41 * (tick * 1.5 - .5));
        }
        c.drawPath(
            mark,
            Paint()
              ..color = Colors.white
              ..strokeWidth = 12
              ..style = PaintingStyle.stroke
              ..strokeJoin = StrokeJoin.round
              ..strokeCap = StrokeCap.round);
      }
      c.restore();
    }
    final tag = phase(.822, 1);
    if (tag > 0) {
      c.translate(355, 68);
      c.rotate(-.6 * math.pow(1 - tag, 3) + .066 * math.sin(tag * math.pi * 2));
      c.scale(math.sin(tag * math.pi * .52) / math.sin(math.pi * .52), 1);
      c.translate(-355, -68);
      final opacity = math.min(1.0, tag * 4);
      _layer(c, 'tag', opacity: opacity);
      _label(c, '×${result.amount}', const Rect.fromLTWH(347.5, 121, 89, 52),
          59, Colors.white.withValues(alpha: opacity));
    }
  }

  double _progress(GiftLevel? item) {
    if (item == null) return 0;
    final span = item.nextMin - item.levelMin;
    return span > 0 ? ((item.exp - item.levelMin) / span).clamp(0.0, 1.0) : 1;
  }

  void _experience(Canvas c) {
    final digits =
        result.amount.toString().codeUnits.map((v) => v - 48).toList();
    final glyphs = [10, ...digits];
    double width(int i) => i == 10
        ? 90
        : i == 1
            ? 72
            : 100;
    final w =
        glyphs.fold(0.0, (v, d) => v + width(d)) + (glyphs.length - 1) * 11;
    final z = math.min(1.0, 408 / w);
    double hit(int i) => .29 + .345 * i / math.max(1, digits.length - 1);
    double touch = 0, progress = 0;
    for (int i = 0; i < digits.length; i++) {
      final at = hit(i);
      touch += math.sin(math.pi * phase(at, at + .085));
      progress += step(at, at + .148) / digits.length;
    }
    final before = result.exp?.before, after = result.exp?.after;
    final upgrade = before?.level != after?.level;
    final flip = upgrade ? step(.78, .91) : 0.0;
    final start = _progress(before), end = _progress(after);
    final fraction = upgrade
        ? (t >= .846 ? end * step(.846, 1) : start + (1 - start) * progress)
        : start + (end - start) * progress;
    final enter = step(0, .166);
    c.translate(240, 314 + 25 * (1 - enter) + touch * 6);
    c.scale(.77 + .23 * enter, 1 - .059 * touch);
    c.translate(-240, -314);
    _layer(c, 'track', opacity: enter);
    if (fraction > 0) {
      c.save();
      c.clipRRect(RRect.fromRectAndRadius(
          Rect.fromLTWH(142, 287, 288 * fraction, 38),
          const Radius.circular(19)));
      _layer(c, 'fill', opacity: enter);
      c.restore();
    }
    c.save();
    c.translate(89, 306);
    c.scale(1, math.cos(math.pi * flip).abs());
    _layer(c, 'level',
        target: const Rect.fromLTWH(-89, -306, 480, 480), opacity: enter);
    final level = flip >= .5 ? after?.level : before?.level;
    _label(
        c,
        level == null ? '经验' : 'Lv.$level',
        const Rect.fromLTWH(-51, -25, 102, 44),
        42,
        const Color(0xff923e14).withValues(alpha: enter));
    c.restore();
    var x = 240 - w * z / 2;
    for (int i = 0; i < glyphs.length; i++) {
      final d = glyphs[i], at = hit(math.max(0, i - 1));
      final u = phase(at - .185, at);
      final impact = math.sin(math.pi * phase(at, at + .060));
      final rise = phase(at + .06, at + .155);
      final dy = (1 - u * u) * 108 + rise * (1 - rise) * 31;
      c.save();
      c.translate(x + width(d) * z / 2, 277);
      if (dy < 40) {
        c.save();
        c.scale((d == 0 ? 46 : 36) * z, 7);
        c.drawRect(
            const Rect.fromLTWH(-1, -1, 2, 2),
            Paint()
              ..shader = ui.Gradient.radial(Offset.zero, 1, [
                const Color(0xff6b240c).withValues(alpha: .49 * (1 - dy / 40)),
                const Color(0x00762808)
              ]));
        c.restore();
      }
      c.translate(0, -dy);
      c.rotate((i.isOdd ? -.078 : .08) * (1 - u));
      c.scale(z * (1 + .044 * impact), z * (1 - .092 * impact));
      _layer(c, 'glyphs',
          source: Rect.fromLTWH(d % 4 * 180.0, d ~/ 4 * 240.0, 180, 240),
          target: const Rect.fromLTWH(-60, -149, 120, 160),
          opacity: math.min(1, u * 3.6) * enter);
      c.restore();
      x += (width(d) + 11) * z;
    }
  }

  @override
  bool shouldRepaint(_Prize old) =>
      old.t != t || old.result != result || old.images != images;
}
