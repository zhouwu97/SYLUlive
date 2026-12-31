part of 'gift_result_view.dart';

extension on _Prize {
  static const _strokes = <List<double>>[
    [127, 218, 144, 215, 138, 228, 143, 242, 132, 237],
    [127, 217, 128, 271],
    [160, 210, 151, 226],
    [157, 218, 175, 216, 165, 227],
    [151, 230, 180, 227, 174, 245],
    [150, 239, 175, 235],
    [150, 246, 174, 243],
    [146, 257, 142, 271],
    [154, 256, 163, 269, 180, 271, 176, 261],
    [156, 251, 166, 257],
    [179, 253, 190, 259],
    [213, 218, 268, 210],
    [229, 208, 234, 221],
    [249, 205, 246, 219],
    [212, 232, 218, 239],
    [209, 245, 222, 244],
    [217, 249, 206, 266],
    [220, 230, 263, 225],
    [223, 230, 224, 249, 216, 270],
    [243, 233, 230, 235, 230, 260, 241, 256],
    [237, 234, 237, 240],
    [230, 242, 243, 240, 243, 247, 230, 250],
    [237, 249, 237, 257],
    [246, 218, 255, 250, 276, 272, 279, 256],
    [264, 234, 256, 254, 243, 265],
    [255, 218, 262, 220],
    [300, 211, 309, 216],
    [296, 229, 316, 219],
    [314, 203, 316, 237],
    [335, 202, 322, 222],
    [331, 211, 349, 210, 336, 226, 323, 232],
    [325, 218, 337, 224],
    [294, 247, 355, 239],
    [325, 232, 319, 250, 309, 261, 295, 266],
    [324, 245, 341, 259, 357, 265]
  ];

  void _slice(Canvas c) {
    if (t < .5) {
      final a = 8 * math.pi * t, b = math.cos(a), edge = math.sin(a).abs() * 49;
      c.translate(240, 240);
      c.rotate(.28 * math.sin(a / 4));
      final paint = Paint()
        ..shader = ui.Gradient.linear(
            const Offset(-190, 0), const Offset(190, 0), const [
          Color(0xff372b22),
          Color(0xff957859),
          Color(0xff644f3a),
          Color(0xff322419)
        ], const [
          0,
          .32,
          .75,
          1
        ]);
      c.drawOval(
          Rect.fromCenter(
              center: Offset.zero, width: 372, height: b.abs() * 364 + edge),
          paint);
      c.drawRect(Rect.fromLTWH(-182, -edge / 2, 364, edge), paint);
      paint.shader = null;
      for (var x = -179.0; x <= 179; x += 4) {
        paint.color =
            x % 3 == 0 ? const Color(0x55f1d5ae) : const Color(0x66201208);
        c.drawRect(
            Rect.fromLTWH(x, -edge / 2, 1 + math.sin(x * 12), edge), paint);
      }
      c.translate(0, -math.sin(a) * 23);
      c.scale(1, b);
      _layer(c, 'base', target: const Rect.fromLTWH(-240, -240, 480, 480));
      return;
    }
    _layer(c, 'base');
    final count = phase(.57, .94) * _strokes.length;
    if (count >= _strokes.length) {
      _layer(c, 'ink');
    } else if (count > 0) {
      // 用笔画中心线作为蒙版，只揭出原断面上的炭化纹理。
      final path = Path();
      for (int j = 0; j < count; j++) {
        final a = _strokes[j],
            u = math.min(1.0, count - j) * (a.length ~/ 2 - 1);
        path.moveTo(a[0], a[1]);
        for (int i = 0; i < u; i++) {
          final v = math.min(1.0, u - i), k = i * 2;
          path.lineTo(a[k] + v * (a[k + 2] - a[k]),
              a[k + 1] + v * (a[k + 3] - a[k + 1]));
        }
      }
      c.saveLayer(const Rect.fromLTWH(90, 160, 300, 150), Paint());
      c.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = 13);
      final ink = images['secret-ink'];
      if (ink != null) {
        c.drawImageRect(
            ink,
            _Prize._sheet,
            _Prize._face,
            Paint()
              ..filterQuality = FilterQuality.low
              ..blendMode = BlendMode.srcIn);
      }
      c.restore();
    }
    if (t > .605 && t < 1) {
      final v = phase(.605, 1);
      c.translate(
          240 + (v * 54 - 32) * 480 / 208, 240 + (7 - 28 * v) * 480 / 208);
      c.skew(math.tan(math.sin(v * 8) * math.pi / 45), 0);
      c.scale(1, 1.04 + v * .58);
      _layer(c, 'smoke',
          target: const Rect.fromLTWH(-240, -240, 480, 480),
          opacity: .8 * math.pow(math.sin(v * math.pi), .8));
    }
  }
}
