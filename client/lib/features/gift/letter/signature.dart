import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../gift_models.dart';
import 'letter_paper.dart' show letterFont;

class HandSignature extends StatelessWidget {
  const HandSignature({
    super.key,
    required this.letter,
    required this.signature,
    required this.ink,
    required this.seal,
  });

  final GiftLetter letter;
  final ui.Image? signature;
  final double ink, seal;

  @override
  Widget build(BuildContext context) {
    final raw = letter.signer.trim();
    final signer = raw.isEmpty ? '沈理校园开发者' : raw;
    final image = signature;
    final date = DateTime.tryParse(letter.date);
    final dateText = date == null
        ? letter.date
        : '${date.year} 年 ${date.month} 月 ${date.day} 日';
    return SizedBox(
        height: 70,
        child: Stack(clipBehavior: Clip.none, children: [
          Positioned(
              right: 39,
              top: 14,
              width: 151,
              height: 20.32,
              child: image != null &&
                      signer.replaceAll(RegExp(r'\s+'), '') == '沈理校园开发者'
                  ? Semantics(
                      label: signer,
                      child: CustomPaint(painter: _Ink(image, ink)))
                  : ClipRect(
                      child: Align(
                          alignment: Alignment.centerRight,
                          child: Opacity(
                              opacity: ink,
                              child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(signer,
                                      style: letterFont.copyWith(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 20))))))),
          Positioned(
              right: 47,
              top: 38.32,
              height: 28,
              width: 220,
              child: Align(
                  alignment: Alignment.centerRight,
                  child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(dateText,
                          style: letterFont.copyWith(fontSize: 15))))),
          if (seal > 0)
            Positioned(
                top: 19,
                right: 2,
                width: 36,
                height: 36,
                child: Transform.rotate(
                    angle: -math.pi / 30,
                    child: Transform.scale(
                        scale: seal >= 1 ? seal - .1 : 1.72 - .82 * seal,
                        child: Opacity(
                            opacity: math.min(1, seal * 1.25),
                            child: RepaintBoundary(
                                child: CustomPaint(painter: _Stamp())))))),
        ]));
  }
}

class _Ink extends CustomPainter {
  _Ink(this.image, this.progress);
  final ui.Image image;
  final double progress;

  // 每字按签名原图的落笔次序展开。只给当前字使用轨迹蒙版。
  static final _strokes = <Path>[
    Path()
      ..moveTo(4, 6)
      ..lineTo(22, 18)
      ..lineTo(4, 25)
      ..lineTo(9, 47)
      ..lineTo(4, 66)
      ..lineTo(38, 10)
      ..lineTo(51, 13)
      ..lineTo(32, 51)
      ..lineTo(55, 30)
      ..lineTo(49, 38)
      ..lineTo(37, 64)
      ..lineTo(64, 60),
    Path()
      ..moveTo(90, 21)
      ..lineTo(112, 16)
      ..lineTo(100, 37)
      ..lineTo(89, 43)
      ..lineTo(106, 36)
      ..lineTo(99, 54)
      ..lineTo(117, 44)
      ..lineTo(117, 24)
      ..lineTo(145, 15)
      ..lineTo(130, 42)
      ..lineTo(115, 39)
      ..lineTo(124, 30)
      ..lineTo(145, 28)
      ..lineTo(129, 50)
      ..lineTo(121, 54)
      ..lineTo(146, 48)
      ..lineTo(115, 64)
      ..lineTo(147, 61),
    Path()
      ..moveTo(167, 33)
      ..lineTo(201, 19)
      ..lineTo(185, 5)
      ..lineTo(181, 69)
      ..lineTo(201, 24)
      ..lineTo(222, 6)
      ..lineTo(215, 18)
      ..lineTo(200, 27)
      ..lineTo(227, 35)
      ..lineTo(201, 54)
      ..lineTo(223, 43)
      ..lineTo(202, 61)
      ..lineTo(225, 68),
    Path()
      ..moveTo(266, 22)
      ..lineTo(263, 67)
      ..lineTo(277, 12)
      ..lineTo(300, 12)
      ..lineTo(308, 70)
      ..lineTo(277, 38)
      ..lineTo(296, 31)
      ..lineTo(278, 53)
      ..lineTo(298, 48)
      ..lineTo(276, 70)
      ..lineTo(311, 65),
    Path()
      ..moveTo(360, 11)
      ..lineTo(407, 7)
      ..lineTo(366, 45)
      ..lineTo(392, 21)
      ..lineTo(381, 56)
      ..lineTo(373, 12)
      ..lineTo(382, 65)
      ..lineTo(383, 27)
      ..lineTo(427, 30)
      ..lineTo(404, 28)
      ..lineTo(404, 73),
    Path()
      ..moveTo(473, 3)
      ..lineTo(455, 56)
      ..lineTo(462, 15)
      ..lineTo(502, 16)
      ..lineTo(481, 35)
      ..lineTo(448, 40)
      ..lineTo(493, 34)
      ..lineTo(455, 72)
      ..lineTo(485, 44)
      ..lineTo(472, 67)
      ..lineTo(503, 73),
    Path()
      ..moveTo(558, 4)
      ..lineTo(530, 44)
      ..lineTo(582, 16)
      ..lineTo(525, 45)
      ..lineTo(562, 31)
      ..lineTo(540, 73)
      ..lineTo(552, 40)
      ..lineTo(573, 51)
      ..lineTo(567, 78)
      ..lineTo(558, 64)
      ..lineTo(580, 64)
  ].map((p) => p.computeMetrics().first).toList();
  static const _left = <double>[0, 78, 156, 244, 332, 437, 515];

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;
    canvas.save();
    canvas.scale(size.width / 587, size.height / 79);
    final paint = Paint()..filterQuality = FilterQuality.medium;
    if (progress < 1) {
      final step = progress * _strokes.length;
      final i = step.floor();
      final stroke = _strokes[i];
      canvas.saveLayer(const Rect.fromLTWH(0, 0, 587, 79), Paint());
      canvas.drawRect(Rect.fromLTWH(0, 0, _left[i], 79), Paint());
      canvas.drawPath(
          stroke.extractPath(0, stroke.length * (step - i)),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 27
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round);
      paint.blendMode = BlendMode.srcIn;
    }
    canvas.drawImage(image, Offset.zero, paint);
    if (progress < 1) canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Ink oldDelegate) =>
      progress != oldDelegate.progress || image != oldDelegate.image;
}

class _Stamp extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    const red = Color(0xe5b61c0e);
    canvas.drawRect(
        (Offset.zero & size).deflate(1.2),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.68
          ..color = red);
    for (int i = 0; i < 4; i++) {
      final text = TextPainter(
          text: TextSpan(
              text: '校沈园理'[i],
              style: const TextStyle(
                  color: red,
                  fontFamily: 'serif',
                  fontFamilyFallback: ['NotoSansCJKsc'],
                  fontSize: 15.84,
                  height: 1,
                  fontWeight: FontWeight.bold)),
          textDirection: TextDirection.ltr)
        ..layout();
      text.paint(
          canvas,
          Offset(10.3 + (i % 2) * 15.6 - text.width / 2,
              11 + (i ~/ 2) * 15.6 - text.height / 2));
      text.dispose();
    }
    final random = math.Random(110159);
    canvas.drawPoints(
        ui.PointMode.points,
        List.generate(1350,
            (_) => Offset(random.nextDouble() * 36, random.nextDouble() * 36)),
        Paint()
          ..color = const Color(0x88fffcf3)
          ..strokeWidth = .29);
  }

  @override
  bool shouldRepaint(_Stamp oldDelegate) => false;
}
