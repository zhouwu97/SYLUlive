import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// 深浅色切换的圆形揭开：先拍下旧画面盖在最上层，换好主题后从按钮处挖开一个越来越大的圆。
class ThemeReveal extends StatefulWidget {
  const ThemeReveal({super.key, required this.child});
  final Widget child;

  /// 从 [center]（全局坐标）揭开新主题，[change] 负责真正切换；系统要求减少动态效果时直接切。
  static Future<void> run(
    BuildContext context,
    Offset center,
    Future<void> Function() change,
  ) =>
      context.findAncestorStateOfType<_ThemeRevealState>()!.run(center, change);

  @override
  State<ThemeReveal> createState() => _ThemeRevealState();
}

class _ThemeRevealState extends State<ThemeReveal>
    with SingleTickerProviderStateMixin {
  final boundary = GlobalKey();
  late final AnimationController reveal;
  ui.Image? snapshot;
  Offset center = Offset.zero;

  @override
  void initState() {
    super.initState();
    reveal = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 560),
    );
  }

  Future<void> run(Offset at, Future<void> Function() change) async {
    final box =
        boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    if (snapshot != null || MediaQuery.disableAnimationsOf(context)) {
      return change();
    }
    final image = box.toImageSync(
      pixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
    setState(() {
      snapshot = image;
      center = box.globalToLocal(at);
    });
    try {
      await change();
      await reveal.forward(from: 0);
    } finally {
      if (mounted) setState(() => snapshot = null);
      image.dispose();
    }
  }

  @override
  void dispose() {
    reveal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = snapshot;
    return Stack(
      alignment: Alignment.topLeft,
      children: [
        RepaintBoundary(key: boundary, child: widget.child),
        if (image != null)
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: reveal,
                builder: (context, _) => CustomPaint(
                  painter: _Reveal(
                    image,
                    center,
                    Curves.easeInOutCubic.transform(reveal.value),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 旧画面减去圆洞：圆从按钮中心长到最远的屏幕角。
class _Reveal extends CustomPainter {
  const _Reveal(this.image, this.center, this.t);
  final ui.Image image;
  final Offset center;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final far = [
      Offset.zero,
      Offset(size.width, 0),
      Offset(0, size.height),
      Offset(size.width, size.height),
    ].map((c) => (c - center).distance).reduce(math.max);
    canvas.clipPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Offset.zero & size)
        ..addOval(Rect.fromCircle(center: center, radius: far * t)),
    );
    paintImage(
      canvas: canvas,
      rect: Offset.zero & size,
      image: image,
      fit: BoxFit.fill,
      filterQuality: FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(_Reveal old) => old.t != t || old.image != image;
}
