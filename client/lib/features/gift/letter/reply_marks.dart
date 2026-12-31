import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'letter_paper.dart' show cinnabar;

enum Writing { grade, square, circle }

class ReplyMark extends StatelessWidget {
  const ReplyMark(
      {super.key,
      required this.kind,
      required this.seed,
      required this.instant,
      this.label = ''});

  final Writing kind;
  final String label;
  final int seed;
  final bool instant;

  @override
  Widget build(BuildContext context) {
    final ms = switch (kind) {
      Writing.grade => 680,
      Writing.square => 155,
      Writing.circle => 195,
    };
    Widget draw(double t) => CustomPaint(painter: _Marks(kind, label, seed, t));
    return RepaintBoundary(
        child: instant
            ? draw(1)
            : TweenAnimationBuilder<double>(
                key: ValueKey(seed),
                tween: Tween(begin: 0, end: 1),
                duration: Duration(milliseconds: ms),
                builder: (context, t, _) => draw(t),
              ));
  }
}

class _Marks extends CustomPainter {
  _Marks(this.kind, this.label, this.seed, this.t);
  final Writing kind;
  final String label;
  final int seed;
  final double t;

  static final _letters = <String, List<Path>>{
    '优': [
      Path()
        ..moveTo(16, 3)
        ..quadraticBezierTo(10, 17, 2, 23),
      Path()
        ..moveTo(11, 15)
        ..quadraticBezierTo(9, 24, 10, 43),
      Path()
        ..moveTo(15, 21)
        ..quadraticBezierTo(24, 17, 42, 14),
      Path()
        ..moveTo(28, 2)
        ..quadraticBezierTo(27, 26, 14, 41),
      Path()
        ..moveTo(28, 17)
        ..quadraticBezierTo(24, 45, 39, 38)
        ..quadraticBezierTo(45, 37, 41, 28),
      Path()
        ..moveTo(34, 5)
        ..lineTo(39, 9),
    ],
    '良': [
      Path()
        ..moveTo(18, 1)
        ..lineTo(25, 6),
      Path()
        ..moveTo(11, 10)
        ..quadraticBezierTo(12, 29, 9, 43)
        ..lineTo(23, 34),
      Path()
        ..moveTo(10, 11)
        ..lineTo(32, 8)
        ..quadraticBezierTo(33, 12, 29, 24),
      Path()
        ..moveTo(14, 18)
        ..lineTo(31, 15),
      Path()
        ..moveTo(12, 25)
        ..lineTo(32, 21),
      Path()
        ..moveTo(40, 23)
        ..quadraticBezierTo(38, 26, 29, 30),
      Path()
        ..moveTo(18, 25)
        ..quadraticBezierTo(32, 38, 44, 39),
    ],
    '中': [
      Path()
        ..moveTo(5, 11)
        ..quadraticBezierTo(7, 18, 7, 29),
      Path()
        ..moveTo(6, 14)
        ..quadraticBezierTo(24, 10, 40, 9)
        ..lineTo(36, 25),
      Path()
        ..moveTo(7, 26)
        ..lineTo(37, 22),
      Path()
        ..moveTo(23, 1)
        ..quadraticBezierTo(21, 20, 22, 44),
    ],
    '及': [
      Path()
        ..moveTo(4, 10)
        ..quadraticBezierTo(14, 8, 32, 4)
        ..lineTo(24, 21)
        ..lineTo(39, 16)
        ..quadraticBezierTo(32, 39, 10, 43),
      Path()
        ..moveTo(17, 10)
        ..quadraticBezierTo(14, 31, 2, 40),
      Path()
        ..moveTo(15, 17)
        ..quadraticBezierTo(26, 34, 43, 41),
    ],
    '格': [
      Path()
        ..moveTo(1, 18)
        ..lineTo(16, 14),
      Path()
        ..moveTo(11, 4)
        ..lineTo(9, 44),
      Path()
        ..moveTo(10, 18)
        ..quadraticBezierTo(7, 26, 0, 33),
      Path()
        ..moveTo(12, 20)
        ..lineTo(17, 24),
      Path()
        ..moveTo(27, 3)
        ..lineTo(18, 15),
      Path()
        ..moveTo(24, 10)
        ..lineTo(38, 7)
        ..quadraticBezierTo(29, 23, 15, 29),
      Path()
        ..moveTo(21, 14)
        ..quadraticBezierTo(30, 22, 44, 24),
      Path()
        ..moveTo(21, 29)
        ..lineTo(23, 42),
      Path()
        ..moveTo(21, 31)
        ..lineTo(39, 28)
        ..lineTo(36, 40),
      Path()
        ..moveTo(22, 40)
        ..lineTo(38, 38),
    ],
    '不': [
      Path()
        ..moveTo(3, 11)
        ..quadraticBezierTo(16, 9, 40, 6),
      Path()
        ..moveTo(27, 8)
        ..quadraticBezierTo(19, 21, 3, 31),
      Path()
        ..moveTo(22, 15)
        ..lineTo(21, 43),
      Path()
        ..moveTo(27, 18)
        ..quadraticBezierTo(35, 21, 41, 29),
    ],
  }.map((k, strokes) =>
      MapEntry(k, strokes.map((p) => p.computeMetrics().first).toList()));

  static final _redCircle = (Path()
        ..moveTo(20, -30)
        ..cubicTo(-29, -44, -78, 4, -34, 26)
        ..cubicTo(5, 46, 58, 19, 49, -13)
        ..quadraticBezierTo(43, -34, 4, -36))
      .computeMetrics()
      .first;
  static final _pencil = (Path()
        ..moveTo(9, -16)
        ..quadraticBezierTo(1, -19, -9, -15)
        ..cubicTo(-19, -11, -25, -2, -22, 6)
        ..cubicTo(-20, 18, -7, 19, 6, 16)
        ..quadraticBezierTo(21, 13, 22, 3)
        ..cubicTo(24, -10, 13, -18, -1, -17)
        ..lineTo(-7, -15))
      .computeMetrics()
      .first;

  @override
  void paint(Canvas canvas, Size size) {
    // 每次选中换一组落笔参数，同一次书写中的位置不随帧跳动。
    final random = math.Random(seed);
    double jitter() => random.nextDouble() * 2 - 1;
    final pen = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    void stroke(ui.PathMetric line, double progress) {
      if (progress > 0) {
        canvas.drawPath(
            line.extractPath(0, line.length * math.min(1, progress)), pen);
      }
    }

    canvas.save();
    switch (kind) {
      case Writing.grade:
        canvas.scale(size.width / 128, size.height / 85);
        canvas.translate(63 + 4 * jitter(), 43 + 3 * jitter());
        canvas.rotate((-9 + 4 * jitter()) * math.pi / 180);
        pen.color = const Color(0xffbc241a);
        final n = label.length;
        final scale = n == 1
            ? 1.08
            : n == 2
                ? .9
                : .73;
        double start = 0;
        for (int i = 0; i < n; i++) {
          canvas.save();
          canvas.scale(scale);
          canvas.translate((i - n / 2) * 45, -20 + 2 * jitter());
          canvas.rotate(5 * jitter() * math.pi / 180);
          for (final part in _letters[label[i]]!) {
            pen.strokeWidth = 3.3 + .46 * jitter();
            stroke(part, (680 * t - start) / 55);
            start += math.max(14.0, 39 / n);
          }
          canvas.restore();
        }
        canvas.scale(
            (n == 1
                    ? 38
                    : n == 2
                        ? 51
                        : 61) /
                50,
            1 + .06 * jitter());
        pen.strokeWidth = 2.7;
        stroke(_redCircle, (680 * t - start) / 179);
      case Writing.circle:
        canvas.translate(size.width / 2, size.height / 2);
        canvas.scale(size.width / 48, size.height / 42);
        canvas.translate(jitter(), jitter() * 2);
        canvas.rotate((-6 + 8 * jitter()) * math.pi / 180);
        for (int i = 0; i < 3; i++) {
          canvas.save();
          canvas.scale(1 + .05 * jitter(), 1 + .06 * jitter());
          pen
            ..strokeWidth = i == 0 ? 1.25 : .65
            ..color = Color(i == 0 ? 0xad2b2a29 : 0x4f2b2a29);
          stroke(_pencil, t);
          canvas.restore();
        }
      case Writing.square:
        final bounds = Offset.zero & size;
        canvas.drawRect(
            bounds.deflate(.625),
            pen
              ..color = cinnabar
              ..strokeWidth = 1.25);
        canvas.clipRect(
            Rect.fromLTWH(1, 1, (size.width - 2) * t, size.height - 2));
        canvas.scale(size.width / 150, size.height / 150);
        for (int i = 0; i < 38; i++) {
          final x = 2 + 4 * i + jitter();
          pen
            ..color =
                const Color(0xff232128).withValues(alpha: .82 + .15 * jitter())
            ..strokeWidth = 7 + 2 * jitter();
          canvas.drawLine(Offset(x, 7 + jitter() * 12),
              Offset(x - 7, 143 + jitter() * 12), pen);
        }
        pen
          ..strokeWidth = .85
          ..color = const Color(0x3bfff9ed);
        for (int i = 0; i < 35; i++) {
          final x = random.nextDouble() * 150;
          canvas.drawLine(Offset(x, random.nextDouble() * 100),
              Offset(x - 5, 60 + random.nextDouble() * 90), pen);
        }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Marks oldDelegate) =>
      seed != oldDelegate.seed ||
      t != oldDelegate.t ||
      label != oldDelegate.label ||
      kind != oldDelegate.kind;
}
