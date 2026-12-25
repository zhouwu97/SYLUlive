import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// 静态背景的大半径模糊：只在内容变化时算一次，存成低分辨率图片，之后每帧直接贴图。
///
/// [ImageFiltered] 即使内容不变，GPU 也会每帧重算；全屏大半径模糊在转场时会掉帧。
/// 图片解码完成、换壁纸、改尺寸都会触发重绘，跟着重算一次。
class BakedImageFilter extends StatelessWidget {
  const BakedImageFilter({
    super.key,
    required this.sigma,
    required this.filterOf,
    required this.child,
  });

  final double sigma;

  /// 按给定半径生成滤镜；低分辨率下半径同比缩小。
  final ui.ImageFilter Function(double sigma) filterOf;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // 内层自己存图后，内容更新不会通知外层重算，嵌套时只由外层存图。
    if (context.findAncestorWidgetOfExactType<BakedImageFilter>() != null) {
      return ImageFiltered(imageFilter: filterOf(sigma), child: child);
    }
    return _BakedFilter(
      // 模糊越大细节越少，存图可以越小，但不低于一倍。
      pixelRatio: math.min(
          MediaQuery.devicePixelRatioOf(context), math.max(1, 10 / sigma)),
      sigma: sigma,
      filterOf: filterOf,
      child: child,
    );
  }
}

class _BakedFilter extends SingleChildRenderObjectWidget {
  const _BakedFilter({
    required this.pixelRatio,
    required this.sigma,
    required this.filterOf,
    required super.child,
  });

  final double pixelRatio;
  final double sigma;
  final ui.ImageFilter Function(double sigma) filterOf;

  /// 大半径模糊在 GPU 上先缩小再放大，渐变里会留下阶梯；再补一次小半径模糊抹平。
  ui.ImageFilter get _filter {
    final radius = sigma * pixelRatio;
    return ui.ImageFilter.compose(
      outer: ui.ImageFilter.blur(
          sigmaX: radius / 5, sigmaY: radius / 5, tileMode: TileMode.clamp),
      inner: filterOf(radius),
    );
  }

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderBakedFilter(pixelRatio, _filter);

  @override
  void updateRenderObject(
          BuildContext context, _RenderBakedFilter renderObject) =>
      renderObject.update(pixelRatio, _filter);
}

class _RenderBakedFilter extends RenderProxyBox {
  _RenderBakedFilter(this._pixelRatio, this._filter);

  double _pixelRatio;
  ui.ImageFilter _filter;

  void update(double pixelRatio, ui.ImageFilter filter) {
    if (pixelRatio == _pixelRatio && filter == _filter) return;
    _pixelRatio = pixelRatio;
    _filter = filter;
    markNeedsPaint();
  }

  @override
  bool get isRepaintBoundary => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.isEmpty) return;
    final layer = OffsetLayer();
    final recording = PaintingContext(layer, Offset.zero & size);
    super.paint(recording, Offset.zero);
    // ignore: invalid_use_of_protected_member
    recording.stopRecordingIfNeeded();
    final sharp =
        layer.toImageSync(Offset.zero & size, pixelRatio: _pixelRatio);
    layer.dispose();

    // 边长带小数时图片向上取整，最后一行一列没有铺满，模糊后整条边会发暗，只取铺满的部分。
    final width = math.max(1, (size.width * _pixelRatio).floor());
    final height = math.max(1, (size.height * _pixelRatio).floor());
    final bounds = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
    final recorder = ui.PictureRecorder();
    Canvas(recorder)
      ..saveLayer(bounds, Paint()..imageFilter = _filter)
      ..clipRect(bounds)
      ..drawImage(sharp, Offset.zero, Paint())
      ..restore();
    final picture = recorder.endRecording();
    final baked = picture.toImageSync(width, height);
    picture.dispose();
    sharp.dispose();

    context.canvas.drawImageRect(baked, bounds, offset & size,
        Paint()..filterQuality = FilterQuality.medium);
    baked.dispose();
  }
}
