import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

/// The background is recorded separately, so glass can never sample itself.
/// Put the entire scrollable page in [background], and the navigation in [overlay].
class LiquidGlassScene extends StatelessWidget {
  const LiquidGlassScene({
    super.key,
    required this.background,
    required this.overlay,
  });

  final Widget background;
  final Widget overlay;

  static LiquidGlassSceneSource? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_SceneScope>()?.source;

  @override
  Widget build(BuildContext context) => LiquidGlassScope(
        child: Stack(fit: StackFit.expand, children: [
          LiquidGlassBackground(child: background),
          overlay,
        ]),
      );
}

/// Keeps Scaffold's bottom-bar layout and body MediaQuery intact while sharing
/// the separately recorded page with a navigation in bottomNavigationBar.
class LiquidGlassScope extends StatefulWidget {
  const LiquidGlassScope(
      {super.key, required this.child, this.composeWithParent = false});
  final Widget child;
  final bool composeWithParent;
  @override
  State<LiquidGlassScope> createState() => _LiquidGlassScopeState();
}

class LiquidGlassBackground extends StatelessWidget {
  const LiquidGlassBackground({super.key, required this.child, this.source});
  final Widget child;
  final LiquidGlassSceneSource? source;
  @override
  Widget build(BuildContext context) {
    final captureSource = source ?? LiquidGlassScene.maybeOf(context)!;
    return _CaptureBoundary(key: captureSource.key, child: child);
  }
}

// 引擎的逐帧回调无法注销。可见场景共享一个回调，离屏后解除订阅。
class _SceneFrames extends ChangeNotifier {
  _SceneFrames() {
    SchedulerBinding.instance
        .addPersistentFrameCallback((_) => notifyListeners());
  }
}

class _LiquidGlassScopeState extends State<LiquidGlassScope> {
  static final _frames = _SceneFrames();
  final source = LiquidGlassSceneSource();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    source.underlay =
        widget.composeWithParent ? LiquidGlassScene.maybeOf(context) : null;
    _frames.removeListener(source.frameChanged);
    if (TickerMode.valuesOf(context).enabled) {
      _frames.addListener(source.frameChanged);
    }
  }

  @override
  void dispose() {
    _frames.removeListener(source.frameChanged);
    source.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _SceneScope(
        source: source,
        child: widget.child,
      );
}

class _SceneScope extends InheritedWidget {
  const _SceneScope({required this.source, required super.child});
  final LiquidGlassSceneSource source;

  @override
  bool updateShouldNotify(_SceneScope oldWidget) => oldWidget.source != source;
}

class LiquidGlassCapture {
  const LiquidGlassCapture(this.image, this.rect);
  final ui.Image image;

  /// Capture bounds in the glass painter's local logical coordinates.
  final Rect rect;
}

class _CaptureBoundary extends SingleChildRenderObjectWidget {
  const _CaptureBoundary({super.key, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderCaptureBoundary();
}

class _RenderCaptureBoundary extends RenderRepaintBoundary {
  ui.Image? captureRegion(Rect bounds, double dpr) {
    final currentLayer = layer;
    if (currentLayer is! OffsetLayer) return null;
    return currentLayer.toImageSync(bounds, pixelRatio: dpr);
  }
}

class LiquidGlassSceneSource extends ChangeNotifier {
  final key = GlobalKey();
  LiquidGlassSceneSource? underlay;
  bool _disposed = false;

  void frameChanged() {
    if (!_disposed) notifyListeners();
  }

  LiquidGlassCapture? capture(RenderBox glass, Rect localBounds, double dpr) {
    final background = key.currentContext?.findRenderObject();
    if (background is! _RenderCaptureBoundary || !background.hasSize) {
      return null;
    }
    final origin = background.globalToLocal(glass.localToGlobal(Offset.zero));
    final bounds =
        localBounds.shift(origin).intersect(Offset.zero & background.size);
    if (bounds.isEmpty) return null;
    final image = background.captureRegion(bounds, dpr.clamp(1.0, 2.0));
    if (image == null) return null;
    final rect = bounds.shift(-origin);
    final behind = underlay?.capture(glass, localBounds, dpr);
    if (behind == null) return LiquidGlassCapture(image, rect);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final scale = dpr.clamp(1.0, 2.0);
    canvas.scale(scale);
    canvas.translate(-behind.rect.left, -behind.rect.top);
    canvas.drawImageRect(
        behind.image,
        Offset.zero &
            Size(behind.image.width.toDouble(), behind.image.height.toDouble()),
        behind.rect,
        Paint());
    canvas.drawImageRect(
        image,
        Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
        rect,
        Paint());
    final picture = recorder.endRecording();
    final composited =
        picture.toImageSync(behind.image.width, behind.image.height);
    picture.dispose();
    image.dispose();
    behind.image.dispose();
    return LiquidGlassCapture(composited, behind.rect);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
