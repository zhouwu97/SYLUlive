import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';

import 'gift_images.dart';
import 'gift_motion.dart';

class GiftBackdrop extends StatelessWidget {
  const GiftBackdrop(
      {super.key,
      required this.pose,
      required this.images,
      required this.dark,
      required this.quiet,
      required this.flash,
      required this.reduced});
  final GiftPose pose;
  final GiftImages images;
  final bool dark, reduced;
  final double quiet, flash;
  @override
  Widget build(BuildContext context) {
    final colors = images.images;
    final small = pose.compact;
    Widget layer(String key, double opacity, {double? height}) => Positioned(
        left: 0,
        top: small
            ? null
            : key == 'lit'
                ? 414
                : 0,
        bottom: small ? -11 : null,
        width: 390,
        height: height ?? 844,
        child: Opacity(
            opacity: opacity,
            child: RawImage(image: colors[key], fit: BoxFit.fill)));
    final dusk = smooth(span(pose.night, 0, .53));
    final night = smooth(span(pose.night, .36, .64));
    final opacity = (dark ? .21 : .73) * (1 - .63 * pose.reading);
    return Stack(fit: StackFit.expand, children: [
      if (night < 1) ...[
        ColoredBox(
            color: dark
                ? const Color(0xc2142f51)
                : Color.fromRGBO(246, 249, 254, .43 + .18 * pose.reading)),
        layer('day', opacity),
        if (dusk > 0) layer('dusk', dusk * (dark ? .53 : 1))
      ],
      if (night > 0)
        Positioned(
            top: small ? null : 0,
            bottom: small ? -11 : null,
            width: 390,
            height: 844,
            child: Transform.translate(
                offset: Offset(0, (small ? 69 : 0) * quiet),
                child: Transform.scale(
                    scale: 1 + (small ? .018 : .064) * quiet,
                    child: Opacity(
                        opacity: night,
                        child: ImageFiltered(
                            enabled: quiet > 0,
                            imageFilter: ui.ImageFilter.blur(
                                sigmaX: 1.65 * quiet,
                                sigmaY: 1.65 * quiet,
                                tileMode: TileMode.clamp),
                            child: RawImage(
                                image: colors['night'],
                                fit: BoxFit.fill,
                                color: Color.fromRGBO(0, 0, 0, .24 * quiet),
                                colorBlendMode: BlendMode.srcATop)))))),
      if (flash > 0) layer('lit', flash, height: 430),
      if (!reduced && quiet < 1)
        _Snow(alpha: (1 - quiet) * (1 - .79 * pose.night) * (dark ? .55 : 1)),
    ]);
  }
}

class _Snow extends StatefulWidget {
  const _Snow({required this.alpha});
  final double alpha;
  @override
  State<_Snow> createState() => _SnowState();
}

class _SnowState extends State<_Snow> with SingleTickerProviderStateMixin {
  late final AnimationController clock =
      AnimationController(vsync: this, duration: const Duration(minutes: 5))
        ..repeat();
  @override
  Widget build(BuildContext context) => RepaintBoundary(
      child: CustomPaint(painter: _SnowPainter(clock, widget.alpha)));
  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }
}

class _SnowPainter extends CustomPainter {
  _SnowPainter(this.clock, this.alpha) : super(repaint: clock);
  final Animation<double> clock;
  final double alpha;
  @override
  void paint(Canvas c, Size size) {
    final sec = clock.value * 300;
    final p = Paint();
    for (int i = 1; i <= 37; i++) {
      final z = i * 37.753 % 1,
          a = i * 121.51 % 410,
          t = sec * (.35 + z * .33) + a;
      final y = (i * i * 37.36 + sec * (6 + 18 * z)) % 856 - 6;
      final x = (a + 10 * math.sin(t) + sec * (2.6 + z) + 410) % 410 - 10;
      p.color =
          Color.fromRGBO(255, 255, 255, alpha * (.65 + .17 * math.sin(t * 2)));
      c.drawCircle(Offset(x, y), .46 + z * z * 1.18, p);
    }
  }

  @override
  bool shouldRepaint(_SnowPainter oldDelegate) => alpha != oldDelegate.alpha;
}

class GiftBoxPainter extends CustomPainter {
  GiftBoxPainter(this.g, this.p, {this.front = false});
  final GiftImages g;
  final GiftPose p;
  final bool front;
  static const full = Rect.fromLTWH(0, 0, 1024, 1390);
  @override
  void paint(Canvas c, Size size) {
    if (p.box == 0) return;
    final brush = Paint()..filterQuality = FilterQuality.low;
    void draw(String key,
        {double opacity = 1,
        Rect? target,
        BlendMode blend = BlendMode.srcOver}) {
      final img = g.images[key];
      if (img == null || opacity <= 0) return;
      brush
        ..color = Color.fromRGBO(255, 255, 255, opacity)
        ..blendMode = blend;
      c.drawImageRect(
          img,
          Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
          target ?? full,
          brush);
    }

    const foot = Rect.fromLTWH(0, 973, 1024, 417);
    final snow =
        smooth(span(p.night, .57, .43)) * (1 - smooth(span(p.by, 186, 86)));
    c.save();
    c.translate(195 + p.bx, (p.compact ? 125 : 201) + 461.5 * .915 + p.by);
    c.scale(p.scale * (1 + .033 * p.squeeze) * 340 / 1024,
        p.scale * (1 - .045 * p.squeeze) * 461.5 / 1390);
    c.translate(-512, -1390 * .915);
    if (front) {
      c.saveLayer(full, Paint());
      draw('back');
      draw('gift-mask', blend: BlendMode.dstIn);
      c.restore();
      draw('snow', opacity: snow, target: foot);
      c.restore();
      return;
    }
    if (p.night < 1) {
      c.save();
      c.translate(512, 1276);
      c.scale(470, 125);
      c.drawCircle(
          Offset.zero,
          1,
          Paint()
            ..shader = ui.Gradient.radial(Offset.zero, 1, [
              Color.fromRGBO(28, 44, 90, .4 * p.shade * (1 - p.night)),
              Colors.transparent
            ]));
      c.restore();
    }
    draw('shadow', opacity: snow, target: foot);
    final r = (p.ribbon * 21).round(), l = (p.lid * 13).round();
    if (p.cover == 1 && r == 0) {
      draw('closed', opacity: p.box);
    } else {
      draw('back');
      if (p.beam > 0) _light(c);
      if (p.cover > 0) {
        if (l == 0 && g.images['bare'] != null) {
          c.drawImageRect(
              g.images['bare']!,
              const Rect.fromLTWH(0, 0, 960, 512),
              const Rect.fromLTWH(32, 432, 960, 512),
              brush..color = Colors.white);
        }
        final key = l > 0 ? 'l' : 'r';
        final atlas = g.images[key];
        if (atlas != null && (l > 0 || r > 0 && r < 21)) {
          final alpha = l > 0 ? p.cover : 1 - smooth(span(r.toDouble(), 17, 4));
          brush.color = Color.fromRGBO(255, 255, 255, alpha);
          for (final (src, dst) in g.frames[key]![(l > 0 ? l : r) - 1]) {
            c.drawImageRect(atlas, src, dst, brush);
          }
        }
      }
      if (!p.front) draw('snow', opacity: snow, target: foot);
    }
    c.restore();
  }

  void _light(Canvas canvas) {
    // 光源在盒口。透明端保留相同的 RGB，避免插值到黑色后在雪地上显灰。
    canvas.save();
    canvas.translate(512, 780);
    canvas.scale(1024 / 340, 1390 / 461.5);
    const bounds = Rect.fromLTWH(-150, -520, 300, 520);
    canvas.clipRect(bounds);
    canvas.saveLayer(
        bounds, Paint()..color = Colors.white.withValues(alpha: p.beam));
    canvas.save();
    canvas.scale(180, 520 * .88);
    canvas.drawRect(
        const Rect.fromLTRB(-1, -1, 1, 0),
        Paint()
          ..shader = ui.Gradient.radial(
              Offset.zero,
              1,
              const [Color(0x70dfe9ff), Color(0x1cdfe9ff), Color(0x00dfe9ff)],
              const [0, .55, 1]));
    canvas.restore();
    // 单独遮罩光层，盒身和投影不参与合成。
    const sides = LinearGradient(colors: [
      Colors.transparent,
      Colors.white,
      Colors.white,
      Colors.transparent
    ], stops: [
      .04,
      .38,
      .62,
      .96
    ]);
    const rim = LinearGradient(
        begin: Alignment.bottomCenter,
        end: Alignment.topCenter,
        colors: [Colors.transparent, Colors.white],
        stops: [0, .16]);
    final mask = Paint()..blendMode = BlendMode.dstIn;
    canvas.drawRect(bounds, mask..shader = sides.createShader(bounds));
    canvas.drawRect(bounds, mask..shader = rim.createShader(bounds));
    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(GiftBoxPainter oldDelegate) => true;
}
