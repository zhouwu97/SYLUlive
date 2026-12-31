import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../gift_motion.dart';
import 'letter_paper.dart';

// 展信和投信使用场景的同一时钟。封口翻面时，口袋和信纸保持独立的前后顺序。
class LetterMotion {
  double x = 0, y = 0, zoom = 1, topFold = 0, bottomFold = 0;
  double ink = 0, seal = 0, corner = 0;
  double envelopeX = 0, envelopeY = 0, envelopeZoom = 1;
  double tilt = 0, turn = 0, flap = 0;
  bool envelopeVisible = false, paperVisible = true;
  bool get folding => topFold > .001 || bottomFold > .001;

  LetterMotion({
    required double ms,
    required double? foldMs,
    required bool compact,
    required bool sent,
    required bool revisit,
    required bool reduced,
  }) {
    if (foldMs != null) {
      _posting(foldMs, compact, sent);
      return;
    }
    if (reduced) {
      ink = 1;
      seal = 1.1;
      return;
    }
    if (revisit) {
      final arrive = _out(ms, 0, 420);
      x = -110 * (1 - arrive);
      y = 300 * (1 - arrive);
      zoom = .2 + .7 * arrive + .1 * _out(ms, 420, 300);
      topFold = 1 - _io(ms, 420, 380);
      bottomFold = 1 - _io(ms, 420, 420);
    } else {
      _opening(ms);
    }
    final sign = ms - (revisit ? 840 : 4610);
    ink = span(sign, 0, 1050);
    seal = _in(sign, 1050, 190) + .1 * _out(sign, 1240, 90);
    if (!revisit) {
      final t = span(sign, 1590, 420);
      corner = _out(sign, 1330, 260) * (1 - rebound(t));
    }
  }

  double _io(double ms, int start, int duration) =>
      easeInOut(span(ms, start, duration));

  double _in(double ms, int start, int duration) {
    return cube(span(ms, start, duration));
  }

  double _out(double ms, int start, int duration) =>
      easeOut(span(ms, start, duration));

  void _opening(double ms) {
    final rise = _io(ms, 0, 640);
    final center = _io(ms, 640, 500);
    envelopeVisible = ms < 4020;
    envelopeY = 118 - 283 * rise + 165 * center + 560 * _in(ms, 3360, 620);
    envelopeZoom = .5 + .5 * center;
    tilt = -4 * (rise - center);
    turn = _io(ms, 1600, 600);
    paperVisible = ms >= 2320;
    if (!paperVisible) return;
    flap = .002 + .998 * _io(ms, 2320, 520);
    final align = _io(ms, 3540, 480);
    y = 4 - 150 * _io(ms, 2840, 520) + 146 * align;
    zoom = .86 + .14 * align;
    topFold = 1 - _io(ms, 4020, 460);
    bottomFold = 1 - _io(ms, 4150, 460);
  }

  void _posting(double ms, bool compact, bool sent) {
    ink = 1;
    seal = 1.1;
    paperVisible = ms < 1880;
    bottomFold = _io(ms, 0, 280);
    topFold = _io(ms, 280, 280);
    zoom = 1 - .14 * _io(ms, 560, 420);
    y = -146 * _io(ms, 560, 420) + 150 * _io(ms, 1080, 380);

    final post = ms - (sent ? 2760 : 1880);
    envelopeVisible = ms >= 560 && post < 900;
    turn = sent ? 1 - _io(ms, 1880, 560) : 1;
    if (ms < 1880) flap = 1 - .998 * _io(ms, 1460, 420);
    final lift = _io(post, 0, 500);
    final fall = _in(post, 500, 400);
    envelopeX = 60 * fall;
    envelopeY = 560 * (1 - _out(ms, 560, 520)) -
        130 * lift +
        (compact ? 382 : 446) * fall;
    envelopeZoom = 1 - .5 * lift - .12 * fall;
    tilt = -4 * (lift - fall);
  }
}

class GiftEnvelope extends CustomPainter {
  GiftEnvelope(this.atlas, this.pose, this.compact, this.sent, this.foreground);

  final ui.Image atlas;
  final LetterMotion pose;
  final bool compact, sent, foreground;

  @override
  void paint(Canvas canvas, Size size) {
    const width = 300.0;
    const height = 188.0;
    const box = Rect.fromLTWH(-150, -94, width, height);
    final paint = Paint()..filterQuality = FilterQuality.low;
    void cell(int i) {
      final w = atlas.width / 2, h = atlas.height / 3;
      // 各收一像素，避免插值采到相邻格的边。
      canvas.drawImageRect(
        atlas,
        Rect.fromLTWH(i % 2 * w, (i ~/ 2) * h, w, h).deflate(1),
        box.deflate(width / w),
        paint,
      );
    }

    void back() {
      cell(3);
      cell(2);
      cell(4);
    }

    canvas.save();
    canvas.translate(
        195 + pose.envelopeX, (compact ? 341 : 417) + pose.envelopeY);
    canvas.scale(pose.envelopeZoom);
    canvas.rotate(pose.tilt * math.pi / 180);
    final opened = pose.flap > .001;
    if (!opened) {
      final theta = (pose.turn - (pose.turn < .5 ? 0 : 1)) * math.pi;
      canvas.transform((Matrix4.identity()
            ..setEntry(3, 2, -.001)
            ..rotateY(theta))
          .storage);
    }
    if (!foreground) {
      canvas.drawRRect(
          RRect.fromRectAndRadius(box.deflate(8).shift(const Offset(0, 14)),
              const Radius.circular(5)),
          Paint()
            ..color = const Color(0x592b1c0a)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 13));
    }
    if (opened) {
      cell(foreground ? 2 : 3);
      // 开到 90° 后，内侧花纹显露，翻盖退到信纸后面。
      if (foreground == (pose.flap < .5)) {
        canvas.translate(0, -94);
        canvas.transform((Matrix4.identity()
              ..setEntry(3, 2, -.001)
              ..rotateX((pose.flap - (foreground ? 0 : 1)) * math.pi))
            .storage);
        canvas.translate(0, foreground ? 94 : -94);
        cell(foreground ? 4 : 5);
      }
    } else if (pose.turn < .5) {
      cell(sent ? 1 : 0);
    } else {
      back();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant GiftEnvelope oldDelegate) =>
      pose != oldDelegate.pose || atlas != oldDelegate.atlas;
}

class FoldedSheet extends StatelessWidget {
  const FoldedSheet(
      {super.key,
      required this.pose,
      required this.content,
      required this.grain});

  final LetterMotion pose;
  final Widget content;
  final ui.Image? grain;

  @override
  Widget build(BuildContext context) {
    // 只给露出的纸面排版。翻过折线后渲染反面的空纸。
    Widget panel(int index, double fold) {
      final top = index * 190.0;
      final direction = index == 0 ? -1 : 1;
      final back = fold > .5;
      // 纸面接近侧立时只画纸背，避免把字行压缩成一条灰线。
      final hideInk =
          index == 2 && pose.flap > .99 ? smooth(span(fold, .18, .22)) : 0.0;
      final angle = direction * (179 * fold - (back ? 180 : 0)) * math.pi / 180;
      final shade = index == 1
          ? math.max(pose.topFold, pose.bottomFold) * .08
          : math.sin(fold * math.pi / 2) * (index == 0 ? .28 : .2);
      return Positioned(
        top: back ? 190 : top,
        left: 0,
        width: 326,
        height: 190,
        child: Transform(
          alignment: (index == 0) != back
              ? Alignment.bottomCenter
              : Alignment.topCenter,
          transform: Matrix4.identity()
            ..setEntry(3, 2, -1 / 1500)
            ..rotateX(angle),
          child: Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.hardEdge,
              children: [
                if (back || hideInk > 0) Stationery(blank: true, grain: grain),
                if (!back && hideInk < 1)
                  Positioned(
                      top: -top,
                      left: 0,
                      width: 326,
                      height: 570,
                      child: hideInk == 0
                          ? content
                          : Opacity(opacity: 1 - hideInk, child: content)),
                if (!back && hideInk < 1 && shade > 0)
                  ColoredBox(
                      color: const Color(0xff1b2440)
                          .withValues(alpha: shade * (1 - hideInk))),
              ]),
        ),
      );
    }

    return ExcludeSemantics(
      child: Stack(clipBehavior: Clip.none, children: [
        const Positioned(
          top: 190,
          left: 0,
          width: 326,
          height: 190,
          child: DecoratedBox(
              decoration: BoxDecoration(boxShadow: [
            BoxShadow(
                color: Color(0x591b2440),
                offset: Offset(0, 14),
                blurRadius: 30,
                spreadRadius: -10),
          ])),
        ),
        panel(1, 0),
        panel(2, pose.bottomFold),
        panel(0, pose.topFold),
      ]),
    );
  }
}
