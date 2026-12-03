import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'dynamics.dart';
import 'scene.dart';

// 渲染与按压手感改编自沈理校园 client/lib/widgets/liquid_glass/（同仓库），
// 光学算法来源见 shaders/guga_glass.frag 头部及 assets/licenses/。
// 与沈理的区别：入口数量可变；可以不给选中项（如单独的“＋”圆钮），
// 此时透镜只在按住时出现，松手后收起。

Future<ui.FragmentProgram>? _program;

Future<ui.FragmentProgram> _loadProgram() {
  final existing = _program;
  if (existing != null) return existing;
  final future = ui.FragmentProgram.fromAsset('shaders/guga_glass.frag');
  _program = future;
  future.then<void>(
    (_) {},
    onError: (Object _, StackTrace _) {
      if (identical(_program, future)) _program = null;
    },
  );
  return future;
}

class GlassItem {
  const GlassItem(this.icon, this.label, {this.key, this.semanticLabel});
  final IconData icon;

  /// 为空时只画图标并垂直居中（用于圆钮）。
  final String label;
  final Key? key;
  final String? semanticLabel;
}

/// 一颗液态玻璃胶囊：按下时透镜从手指处鼓起、可左右拖动，松手触发所在入口。
class GlassBar extends StatefulWidget {
  const GlassBar({
    super.key,
    required this.items,
    required this.onTap,
    this.selected,
    this.alwaysAccent = false,
    this.iconSize = 24,
  });

  final List<GlassItem> items;
  final ValueChanged<int> onTap;

  /// 静止时透镜停留的入口；为空时透镜只在按压期间出现。
  final int? selected;

  /// 图标始终使用主色（添加圆钮）。
  final bool alwaysAccent;
  final double iconSize;

  @override
  State<GlassBar> createState() => _GlassBarState();
}

class _GlassBarState extends State<GlassBar> with TickerProviderStateMixin {
  late final LiquidGlassDynamics _fluid;
  late final AnimationController _show;
  final _box = GlobalKey();
  int? _pointer;
  double _itemWidth = 1;
  double _startY = 0;
  Offset _light = const Offset(40, 0);

  int get _count => widget.items.length;

  @override
  void initState() {
    super.initState();
    _fluid = LiquidGlassDynamics(
      vsync: this,
      maxIndex: (_count - 1).toDouble(),
      index: (widget.selected ?? 0).toDouble(),
      shapeElasticity: 1.35,
    );
    _show = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 160),
      value: widget.selected == null ? 0 : 1,
    );
  }

  @override
  void didUpdateWidget(GlassBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected == widget.selected || _pointer != null) return;
    final selected = widget.selected;
    if (selected == null) {
      _show.animateTo(0, curve: Curves.easeInCubic);
    } else {
      if (_show.value < .05) _fluid.snapTo(selected.toDouble());
      _fluid.releaseTo(selected.toDouble());
      _show.forward();
    }
  }

  @override
  void dispose() {
    _pointer = null;
    _fluid.dispose();
    _show.dispose();
    super.dispose();
  }

  RenderBox? get _render =>
      _box.currentContext?.findRenderObject() as RenderBox?;
  double _position(double x) => (x - 4) / _itemWidth - .5;
  int _index(double x) => ((x - 4) / _itemWidth).floor().clamp(0, _count - 1);

  void _down(PointerDownEvent event) {
    final box = _render;
    if (_pointer != null || event.buttons != kPrimaryButton || box == null) {
      return;
    }
    final p = box.globalToLocal(event.position);
    _pointer = event.pointer;
    _startY = p.dy;
    _light = p;
    if (_show.value < .05) {
      _fluid.snapTo(_position(p.dx).clamp(0, _count - 1).toDouble());
    }
    _show.forward();
    _fluid.grab();
    _fluid.dragTo(_position(p.dx));
  }

  void _move(PointerMoveEvent event) {
    final box = _render;
    if (event.pointer != _pointer || box == null) return;
    final p = box.globalToLocal(event.position);
    _light = p;
    _fluid.dragTo(_position(p.dx), pullY: (p.dy - _startY) * .25);
  }

  void _up(PointerUpEvent event) {
    final box = _render;
    if (event.pointer != _pointer || box == null) return;
    _pointer = null;
    final p = box.globalToLocal(event.position);
    final target = _index(p.dx);
    final inside = (Offset.zero & box.size).inflate(24).contains(p);
    _settle(target);
    if (inside) widget.onTap(target);
  }

  void _cancel(PointerCancelEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    _settle(_fluid.position.round().clamp(0, _count - 1));
  }

  void _settle(int target) {
    final selected = widget.selected;
    _fluid.releaseTo((selected ?? target).toDouble());
    if (selected == null) {
      _show.animateTo(
        0,
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeInCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth, height = constraints.maxHeight;
        _itemWidth = (width - 8) / _count;
        _fluid.configure(_itemWidth);
        _fluid.reduced = MediaQuery.disableAnimationsOf(context);
        return AnimatedBuilder(
          animation: Listenable.merge([_fluid, _show]),
          builder: (context, _) {
            final press = _fluid.pressure, visible = _show.value;
            final lens = Rect.fromCenter(
              center: Offset(
                4 +
                    (_fluid.position.clamp(-.12, _count - 1 + .12) + .5) *
                        _itemWidth,
                height / 2 + _fluid.vertical,
              ),
              width: _itemWidth * (1 + .30 * press) * visible,
              height: (height - 8) * (1 + .39 * press) * visible,
            );
            return Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: _down,
              onPointerMove: _move,
              onPointerUp: _up,
              onPointerCancel: _cancel,
              child: SizedBox(
                key: _box,
                width: width,
                height: height,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      child: RepaintBoundary(
                        child: _GlassRenderer(
                          lens: lens,
                          press: press,
                          bend: _fluid.bend,
                          stretch: _fluid.stretch,
                          angle: _fluid.angle,
                          energy: _fluid.energy,
                          pointer: _light,
                          items: widget.items,
                          accent: scheme.primary,
                          unselected: widget.alwaysAccent
                              ? scheme.primary
                              : scheme.onSurface,
                          iconSize: widget.iconSize,
                        ),
                      ),
                    ),
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Row(
                          children: [
                            for (final (i, item) in widget.items.indexed)
                              Expanded(
                                child: Semantics(
                                  button: true,
                                  selected: widget.selected == i,
                                  label: item.semanticLabel ?? item.label,
                                  onTap: () => widget.onTap(i),
                                  child: SizedBox.expand(
                                    key: item.key,
                                    child: const ColoredBox(
                                      color: Colors.transparent,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _GlassRenderer extends StatefulWidget {
  const _GlassRenderer({
    required this.lens,
    required this.press,
    required this.bend,
    required this.stretch,
    required this.angle,
    required this.energy,
    required this.pointer,
    required this.items,
    required this.accent,
    required this.unselected,
    required this.iconSize,
  });

  final Rect lens;
  final double press, stretch, angle, energy, iconSize;
  final Offset bend, pointer;
  final List<GlassItem> items;
  final Color accent, unselected;

  @override
  State<_GlassRenderer> createState() => _GlassRendererState();
}

class _GlassRendererState extends State<_GlassRenderer> {
  final _paintKey = GlobalKey();
  final _resources = _GlassResources();
  ui.FragmentShader? _shader;

  @override
  void initState() {
    super.initState();
    _loadProgram().then(
      (program) {
        if (mounted) setState(() => _shader = program.fragmentShader());
      },
      onError: (Object _) {
        /* 不支持着色器时保留磨砂玻璃降级样式。 */
      },
    );
  }

  @override
  void dispose() {
    _shader?.dispose();
    _resources.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final source = LiquidGlassScene.maybeOf(context);
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final label = theme.textTheme.labelSmall;
    final paint = CustomPaint(
      key: _paintKey,
      painter: _GlassPainter(
        source: source,
        paintKey: _paintKey,
        resources: _resources,
        shader: _shader,
        settings: widget,
        dark: dark,
        background: dark ? const Color(0xFF2A2E31) : const Color(0xFFF8F8F6),
        dpr: MediaQuery.devicePixelRatioOf(context),
        textScale: MediaQuery.textScalerOf(context).scale(12) / 12,
        fontFamily: label?.fontFamily,
        fontFamilyFallback: label?.fontFamilyFallback,
      ),
      child: const SizedBox.expand(),
    );
    if (_shader != null && source != null) return paint;
    return LayoutBuilder(
      builder: (context, c) => ClipRRect(
        borderRadius: BorderRadius.circular(c.maxHeight / 2),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: paint,
        ),
      ),
    );
  }
}

class _GlassResources {
  ui.Image? atlas, capture, blurred;
  Object? atlasSignature;

  void dispose() {
    atlas?.dispose();
    capture?.dispose();
    blurred?.dispose();
  }
}

class _GlassPainter extends CustomPainter {
  _GlassPainter({
    required this.source,
    required this.paintKey,
    required this.resources,
    required this.shader,
    required this.settings,
    required this.dark,
    required this.background,
    required this.dpr,
    required this.textScale,
    this.fontFamily,
    this.fontFamilyFallback,
  }) : super(repaint: source);

  final LiquidGlassSceneSource? source;
  final GlobalKey paintKey;
  final _GlassResources resources;
  final ui.FragmentShader? shader;
  final _GlassRenderer settings;
  final bool dark;
  final Color background;
  final double dpr, textScale;
  final String? fontFamily;
  final List<String>? fontFamilyFallback;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final radius = Radius.circular(size.height / 2);
    final dock = RRect.fromRectAndRadius(Offset.zero & size, radius);
    canvas.drawShadow(
      Path()..addRRect(dock),
      Colors.black.withValues(alpha: dark ? .5 : .2),
      10,
      true,
    );
    final shader = this.shader;
    final box = paintKey.currentContext?.findRenderObject();
    LiquidGlassCapture? capture;
    if (shader != null && box is RenderBox && source != null) {
      try {
        capture = source!.capture(box, (Offset.zero & size).inflate(48), dpr);
      } catch (_) {
        capture = null;
      }
    }
    if (shader == null || capture == null) {
      _fallback(canvas, size, dock);
      return;
    }
    final oldCapture = resources.capture, oldBlurred = resources.blurred;
    resources.capture = capture.image;
    final ratio = capture.image.width / capture.rect.width;
    final recorder = ui.PictureRecorder();
    final blurCanvas = Canvas(recorder);
    blurCanvas.saveLayer(
      null,
      Paint()
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: 6 * ratio,
          sigmaY: 6 * ratio,
          tileMode: TileMode.clamp,
        ),
    );
    blurCanvas.drawImage(capture.image, Offset.zero, Paint());
    blurCanvas.restore();
    final picture = recorder.endRecording();
    resources.blurred = picture.toImageSync(
      capture.image.width,
      capture.image.height,
    );
    picture.dispose();
    _ensureAtlas(size);
    shader.setImageSampler(0, resources.blurred!);
    shader.setImageSampler(1, resources.atlas!);
    shader.setImageSampler(2, capture.image);
    final along = 1 + settings.stretch, across = 1 / along;
    final c = math.cos(settings.angle), s = math.sin(settings.angle);
    final a = along * c * c + across * s * s;
    final b = (along - across) * c * s;
    final d = along * s * s + across * c * c;
    final values = <double>[
      size.width,
      size.height,
      capture.rect.left,
      capture.rect.top,
      capture.rect.width,
      capture.rect.height,
      settings.lens.left,
      settings.lens.top,
      settings.lens.width,
      settings.lens.height,
      settings.pointer.dx,
      settings.pointer.dy,
      settings.press,
      dark ? 1 : 0,
      24,
      24,
      14,
      10,
      .5,
      dark ? .52 : .6,
      0,
      dpr,
      settings.bend.dx,
      settings.bend.dy,
      d,
      -b,
      -b,
      a,
      settings.energy,
      0,
      background.r,
      background.g,
      background.b,
      settings.items.length.toDouble(),
    ];
    for (var i = 0; i < values.length; i++) {
      shader.setFloat(i, values[i]);
    }
    canvas.drawRect((Offset.zero & size).inflate(48), Paint()..shader = shader);
    oldCapture?.dispose();
    oldBlurred?.dispose();
  }

  void _ensureAtlas(Size size) {
    final signature = Object.hash(
      size,
      dark,
      textScale,
      dpr,
      settings.accent,
      settings.unselected,
      settings.iconSize,
      Object.hashAll(settings.items.map((e) => Object.hash(e.icon, e.label))),
    );
    if (resources.atlasSignature == signature) return;
    final scale = dpr.clamp(1.0, 3.0);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(scale);
    _drawItems(canvas, size, false);
    canvas.translate(0, size.height);
    _drawItems(canvas, size, true);
    final picture = recorder.endRecording();
    final previous = resources.atlas;
    resources.atlas = picture.toImageSync(
      (size.width * scale).ceil(),
      (size.height * 2 * scale).ceil(),
    );
    resources.atlasSignature = signature;
    picture.dispose();
    previous?.dispose();
  }

  void _drawItems(Canvas canvas, Size size, bool accent) {
    final color = accent ? settings.accent : settings.unselected;
    final count = settings.items.length;
    final item = (size.width - 8) / count;
    for (var i = 0; i < count; i++) {
      final entry = settings.items[i];
      final center = 4 + (i + .5) * item;
      final iconSize = settings.iconSize;
      final iconTop = entry.label.isEmpty
          ? (size.height - iconSize) / 2
          : size.height / 2 - 20;
      final icon = TextPainter(
        text: TextSpan(
          text: String.fromCharCode(entry.icon.codePoint),
          style: TextStyle(
            fontFamily: entry.icon.fontFamily,
            package: entry.icon.fontPackage,
            fontSize: iconSize,
            color: color,
            height: 1,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      icon.paint(canvas, Offset(center - icon.width / 2, iconTop));
      icon.dispose();
      if (entry.label.isEmpty) continue;
      final label = TextPainter(
        text: TextSpan(
          text: entry.label,
          style: TextStyle(
            fontFamily: fontFamily,
            fontFamilyFallback: fontFamilyFallback,
            fontSize: 10.5 * textScale.clamp(1.0, 1.2),
            fontWeight: FontWeight.w600,
            color: color,
            height: 1.1,
          ),
        ),
        maxLines: 1,
        ellipsis: '…',
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: item - 4);
      label.paint(
        canvas,
        Offset(center - label.width / 2, size.height / 2 + 7),
      );
      label.dispose();
    }
  }

  void _fallback(Canvas canvas, Size size, RRect dock) {
    canvas.drawRRect(
      dock,
      Paint()..color = background.withValues(alpha: dark ? .72 : .78),
    );
    _drawItems(canvas, size, false);
    if (settings.lens.isEmpty) return;
    canvas.save();
    canvas.clipRRect(
      RRect.fromRectAndRadius(
        settings.lens,
        Radius.circular(settings.lens.shortestSide / 2),
      ),
    );
    canvas.drawRRect(
      dock,
      Paint()
        ..color = Color.alphaBlend(
          settings.accent.withValues(alpha: .12),
          background,
        ),
    );
    _drawItems(canvas, size, true);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlassPainter oldDelegate) => true;
}
